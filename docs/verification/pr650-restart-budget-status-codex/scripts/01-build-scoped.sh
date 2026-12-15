#!/usr/bin/env bash
# Build base and head with a Go overlay that scopes every cached object to our namespace.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HARNESS_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(git rev-parse --show-toplevel)
env_file=${PR650_ENV_FILE:-$HARNESS_DIR/results/live-latest.env}
[ -r "$env_file" ] || { echo "run 00-setup.sh first" >&2; exit 2; }
# shellcheck disable=SC1090
. "$env_file"

base_dir=${PR650_BASE_DIR:-$(cd "$REPO_ROOT/.." && pwd)/rbg-pr650-base}
head_dir=${PR650_HEAD_DIR:-$REPO_ROOT}
[ "$(git -C "$base_dir" rev-parse HEAD)" = "$PR650_BASE_SHA" ] || {
  echo "base worktree must be detached at $PR650_BASE_SHA: $base_dir" >&2
  exit 2
}
[ "$(git -C "$head_dir" merge-base --is-ancestor "$PR650_HEAD_SHA" HEAD >/dev/null 2>&1; echo $?)" -eq 0 ] || {
  echo "head worktree does not contain reviewed head $PR650_HEAD_SHA" >&2
  exit 2
}
git -C "$head_dir" diff --quiet "$PR650_HEAD_SHA" -- api cmd internal pkg test \
  ':(exclude)internal/controller/workloads/pr650_verification_test.go' || {
  echo "head worktree has production changes beyond the reviewed head" >&2
  exit 2
}

build_one() {
  local source_dir=$1 side=$2 scoped overlay binary source_file
  scoped="$PR650_WORK_DIR/$side-main.go"
  overlay="$PR650_WORK_DIR/$side-overlay.json"
  binary="$PR650_WORK_DIR/$side-rbgs"
  source_file=$(cd "$source_dir" && pwd)/cmd/rbgs/main.go
  awk '
    /^[\t ]*corev1 "k8s.io\/api\/core\/v1"$/ {
      print
      print "\t\"k8s.io/apimachinery/pkg/fields\""
      next
    }
    /^func cacheOptions\(\) cache.Options \{$/ {
      print "// REVIEW-ONLY, never commit. An unpatched build rejects this flag."
      print "var reviewScopeNamespace = flag.String(\"review-scope-namespace\", \"\", \"REVIEW-ONLY: cache only this namespace\")"
      print ""
      print "func cacheOptions() cache.Options {"
      print "\tkeyExistsRequirement, err := labels.NewRequirement(constants.GroupNameLabelKey, selection.Exists, nil)"
      print "\tif err != nil {"
      print "\t\tpanic(err)"
      print "\t}"
      print "\tkeyExistsSelector := labels.NewSelector().Add(*keyExistsRequirement)"
      print "\topts := cache.Options{"
      print "\t\tScheme: scheme,"
      print "\t\tByObject: map[client.Object]cache.ByObject{"
      print "\t\t\t&corev1.Service{}:   {Label: keyExistsSelector},"
      print "\t\t\t&corev1.ConfigMap{}: {Label: keyExistsSelector},"
      print "\t\t},"
      print "\t}"
      print "\tns := *reviewScopeNamespace"
      print "\tif ns == \"\" {"
      print "\t\tpanic(\"--review-scope-namespace is not set\")"
      print "\t}"
      print "\tsetupLog.Info(\"REVIEW-ONLY: the cache is scoped to one namespace\", \"namespace\", ns)"
      print "\topts.DefaultFieldSelector = fields.OneTermEqualSelector(\"metadata.namespace\", ns)"
      print "\topts.ByObject[&corev1.Node{}] = cache.ByObject{Field: fields.Everything()}"
      print "\topts.ByObject[&apiextv1.CustomResourceDefinition{}] = cache.ByObject{Field: fields.Everything()}"
      print "\topts.ByObject[&workloadsv1alpha2.ClusterEngineRuntimeProfile{}] = cache.ByObject{"
      print "\t\tField: fields.Everything(),"
      print "\t\tLabel: labels.SelectorFromSet(labels.Set{\"rbg-conventions/scope\": ns}),"
      print "\t}"
      print "\treturn opts"
      print "}"
      skip = 1
      next
    }
    skip == 1 {
      if ($0 == "}") skip = 0
      next
    }
    { print }
  ' "$source_file" >"$scoped"
  grep -q 'DefaultFieldSelector = fields.OneTermEqualSelector("metadata.namespace", ns)' "$scoped" || {
    echo "failed to add namespace scope for $side" >&2
    exit 2
  }
  grep -q '"k8s.io/apimachinery/pkg/fields"' "$scoped" || {
    echo "failed to add the fields import for $side" >&2
    exit 2
  }
  grep -q 'rbg-conventions/scope' "$scoped" || {
    echo "failed to isolate ClusterEngineRuntimeProfiles for $side" >&2
    exit 2
  }
  jq -n --arg source "$source_file" --arg scoped "$scoped" '{Replace:{($source):$scoped}}' >"$overlay"
  (cd "$source_dir" && go build -overlay="$overlay" -o "$binary" ./cmd/rbgs)
  printf '%s\n' "$side source=$source_dir binary=$binary namespace=$PR650_NAMESPACE"
}

build_one "$base_dir" base
build_one "$head_dir" head
git -C "$base_dir" diff --quiet -- cmd/rbgs/main.go
git -C "$head_dir" diff --quiet "$PR650_HEAD_SHA" -- cmd/rbgs/main.go
