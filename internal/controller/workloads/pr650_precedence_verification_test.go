/*
Copyright 2026 The RBG Authors.

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

package workloads

import (
	"context"
	stderrors "errors"
	"testing"

	corev1 "k8s.io/api/core/v1"
	apimeta "k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/client-go/tools/record"
	"sigs.k8s.io/controller-runtime/pkg/client"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"
	"sigs.k8s.io/controller-runtime/pkg/client/interceptor"

	workloadconstants "sigs.k8s.io/rbgs/api/workloads/constants"
	workloadsv1alpha2 "sigs.k8s.io/rbgs/api/workloads/v1alpha2"
)

func pr650PrecedenceObjects(rbg *workloadsv1alpha2.RoleBasedGroup) []client.Object {
	objects := []client.Object{rbg}
	for i := range rbg.Spec.Roles {
		role := &rbg.Spec.Roles[i]
		reason := workloadconstants.ProgressingReasonPermissionDenied
		if i == 1 {
			reason = workloadconstants.ProgressingReasonRestartBudgetExceeded
		}
		objects = append(objects, &workloadsv1alpha2.RoleInstanceSet{
			ObjectMeta: metav1.ObjectMeta{
				Name:       rbg.GetWorkloadName(role),
				Namespace:  rbg.Namespace,
				Generation: rbg.Generation,
				Labels:     map[string]string{workloadconstants.GroupNameLabelKey: rbg.Name},
				OwnerReferences: []metav1.OwnerReference{
					*metav1.NewControllerRef(rbg, workloadsv1alpha2.SchemeGroupVersion.WithKind("RoleBasedGroup")),
				},
			},
			Status: workloadsv1alpha2.RoleInstanceSetStatus{
				ObservedGeneration: rbg.Generation,
				Conditions: []workloadsv1alpha2.RoleInstanceSetCondition{{
					Type:               workloadsv1alpha2.RoleInstanceSetProgressing,
					Status:             corev1.ConditionTrue,
					Reason:             reason,
					ObservedGeneration: rbg.Generation,
				}},
			},
		})
	}
	return objects
}

func pr650PrecedenceClient(t *testing.T, rbg *workloadsv1alpha2.RoleBasedGroup, failRuntimeRead bool) client.Client {
	t.Helper()
	scheme := runtime.NewScheme()
	if err := workloadsv1alpha2.AddToScheme(scheme); err != nil {
		t.Fatal(err)
	}
	objects := pr650PrecedenceObjects(rbg)
	return fake.NewClientBuilder().
		WithScheme(scheme).
		WithStatusSubresource(objects...).
		WithObjects(objects...).
		WithInterceptorFuncs(interceptor.Funcs{
			Get: func(ctx context.Context, cli client.WithWatch, key client.ObjectKey, obj client.Object, opts ...client.GetOption) error {
				if _, ok := obj.(*workloadsv1alpha2.CoordinatedPolicy); ok && failRuntimeRead {
					return stderrors.New("coordinated policy read timed out")
				}
				return cli.Get(ctx, key, obj, opts...)
			},
		}).
		Build()
}

// Contract: a runtime-fact read failure must not let the residual budget fact
// hide a higher-priority blocker confirmed by a successful child read.
func TestPR650RuntimeFailureDoesNotMaskHigherPriorityChildBlocker(t *testing.T) {
	ctx := context.Background()
	rbg := newProgressingRBG()
	rbg.Namespace = "default"
	rbg.UID = "rbg-uid"
	c := pr650PrecedenceClient(t, rbg, true)
	r := &RoleBasedGroupReconciler{client: c, apiReader: c, scheme: c.Scheme(), recorder: record.NewFakeRecorder(10)}

	r.updateRBGWorkloadConditions(ctx, rbg, readyRoleStatuses(), expectedRevisions(), r.observeRuntimeFacts(ctx, rbg), newRBGEntryBlockers(rbg))

	progressing := apimeta.FindStatusCondition(rbg.Status.Conditions, string(workloadsv1alpha2.RoleBasedGroupProgressing))
	if progressing == nil || progressing.Status != metav1.ConditionTrue || progressing.Reason != workloadconstants.ProgressingReasonPermissionDenied {
		t.Fatalf("runtime observation failure masked PermissionDenied with a lower-priority reason: %+v", progressing)
	}
}

// Contract: an unclassified own-operation error and a fresh child blocker must
// still compete through the documented family precedence.
func TestPR650UnclassifiedOwnFailureDoesNotMaskHigherPriorityChildBlocker(t *testing.T) {
	ctx := context.Background()
	rbg := newProgressingRBG()
	rbg.Namespace = "default"
	rbg.UID = "rbg-uid"
	c := pr650PrecedenceClient(t, rbg, false)
	r := &RoleBasedGroupReconciler{client: c, apiReader: c, scheme: c.Scheme(), recorder: record.NewFakeRecorder(10)}

	if err := r.reportRBGProgressingBlocker(ctx, rbg, newRBGEntryBlockers(rbg),
		workloadconstants.ProgressingReasonUnclassifiedBlocker, "own operation failed"); err != nil {
		t.Fatal(err)
	}

	progressing := apimeta.FindStatusCondition(rbg.Status.Conditions, string(workloadsv1alpha2.RoleBasedGroupProgressing))
	if progressing == nil || progressing.Status != metav1.ConditionTrue || progressing.Reason != workloadconstants.ProgressingReasonPermissionDenied {
		t.Fatalf("unclassified own failure masked PermissionDenied with a lower-priority reason: %+v", progressing)
	}
}

// Contract: a claimability failure is an unconfirmed child, not a deliberately
// absent dependency-gated child whose recovery state can be cleared by a sibling.
func TestPR650ClaimabilityFailureDoesNotBecomeDependencyGatedClearance(t *testing.T) {
	rbg := newProgressingRBG()
	observations := map[string]risObservation{
		"decode": {exists: false, claimabilityFailure: true},
		"prefill": {
			exists:     true,
			generation: rbg.Generation,
			degraded: &workloadsv1alpha2.RoleInstanceSetCondition{
				Type:               workloadsv1alpha2.RoleInstanceSetDegraded,
				Status:             corev1.ConditionFalse,
				Reason:             workloadconstants.DegradedReasonAsExpected,
				ObservedGeneration: rbg.Generation,
			},
		},
	}
	r := &RoleBasedGroupReconciler{}
	r.updateRBGDegradedCondition(rbg, observations, rbgRuntimeFacts{depsNotReady: []string{"decode"}})

	degraded := apimeta.FindStatusCondition(rbg.Status.Conditions, string(workloadsv1alpha2.RoleBasedGroupDegraded))
	if degraded == nil || degraded.Status != metav1.ConditionUnknown || degraded.Reason != workloadconstants.DegradedReasonObservationIncomplete {
		t.Fatalf("foreign child was incorrectly treated as dependency-gated clearance: %+v", degraded)
	}
}
