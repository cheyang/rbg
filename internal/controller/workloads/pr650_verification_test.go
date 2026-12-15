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
	"strings"
	"testing"

	corev1 "k8s.io/api/core/v1"
	apimeta "k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/client-go/tools/record"
	"sigs.k8s.io/controller-runtime/pkg/client"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"

	workloadconstants "sigs.k8s.io/rbgs/api/workloads/constants"
	workloadsv1alpha2 "sigs.k8s.io/rbgs/api/workloads/v1alpha2"
)

// Contract: a role-observation error must not erase restart-budget exhaustion
// that both the entry condition and fresh child observations confirm.
func TestPR650ReportRoleObservationErrorRetainsRestartBudgetContract(t *testing.T) {
	ctx := context.Background()
	rbg := newProgressingRBG()
	rbg.Namespace = "default"
	rbg.UID = "rbg-uid"
	rbg.Status.ObservedGeneration = rbg.Generation
	rbg.Status.Conditions = []metav1.Condition{{
		Type:               string(workloadsv1alpha2.RoleBasedGroupProgressing),
		Status:             metav1.ConditionTrue,
		Reason:             workloadconstants.ProgressingReasonRestartBudgetExceeded,
		Message:            "RestartBudgetExceeded affects 2 roles decode, prefill",
		ObservedGeneration: rbg.Generation,
	}}

	scheme := runtime.NewScheme()
	if err := workloadsv1alpha2.AddToScheme(scheme); err != nil {
		t.Fatal(err)
	}
	objects := []client.Object{rbg}
	for i := range rbg.Spec.Roles {
		role := &rbg.Spec.Roles[i]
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
				Conditions: []workloadsv1alpha2.RoleInstanceSetCondition{
					{
						Type:               workloadsv1alpha2.RoleInstanceSetProgressing,
						Status:             corev1.ConditionTrue,
						Reason:             workloadconstants.ProgressingReasonRestartBudgetExceeded,
						ObservedGeneration: rbg.Generation,
					},
					{
						Type:               workloadsv1alpha2.RoleInstanceSetDegraded,
						Status:             corev1.ConditionTrue,
						Reason:             workloadconstants.ProgressingReasonGroupRestartBudgetExceeded,
						ObservedGeneration: rbg.Generation,
					},
				},
			},
		})
	}
	c := fake.NewClientBuilder().WithScheme(scheme).WithStatusSubresource(objects...).WithObjects(objects...).Build()
	r := &RoleBasedGroupReconciler{client: c, apiReader: c, scheme: scheme, recorder: record.NewFakeRecorder(10)}

	cause := stderrors.New("rollout status read timed out")
	if err := r.reportRoleObservationError(ctx, rbg, newRBGEntryBlockers(rbg), cause); !stderrors.Is(err, cause) {
		t.Fatalf("reportRoleObservationError() error = %v, want original cause", err)
	}
	progressing := apimeta.FindStatusCondition(rbg.Status.Conditions, string(workloadsv1alpha2.RoleBasedGroupProgressing))
	if progressing == nil {
		t.Fatal("Progressing condition is missing")
	}
	if progressing.Status != metav1.ConditionTrue || progressing.Reason != workloadconstants.ProgressingReasonRestartBudgetExceeded {
		t.Fatalf("fresh child restart-budget evidence was erased: %+v", progressing)
	}
	if !strings.Contains(progressing.Message, observationIncompleteSuffixSeparator) ||
		!strings.Contains(progressing.Message, cause.Error()) {
		t.Fatalf("retained blocker must record the incomplete observation: %+v", progressing)
	}
}
