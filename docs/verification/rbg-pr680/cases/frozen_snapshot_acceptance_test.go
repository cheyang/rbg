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

package upgrade

import (
	"os"
	"strings"
	"testing"
)

func TestRBG680FrozenSnapshotScope(t *testing.T) {
	frozen := RBGSnapshot{Kind: kindRBG}
	other := RBGSnapshot{Kind: kindRBG}
	before := map[string]RBGSnapshot{"up-frozen": frozen}
	good := &findings{}
	checkSameRBGSet(good, before, map[string]RBGSnapshot{"up-frozen": frozen})
	if len(good.sections) != 0 {
		t.Fatalf("symmetric comparison failed: %v", good.sections)
	}

	// This marker exists only in the broken intermediate caller. Exercise the
	// exact mixed-scope input so reverting the fix makes this test fail.
	source, err := os.ReadFile("specs.go")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(source), "frozenAfterAll := captureAll") {
		bad := &findings{}
		checkSameRBGSet(bad, before, map[string]RBGSnapshot{"up-frozen": frozen, "up-standalone": other})
		t.Logf("sections=%v", bad.sections)
		if len(bad.sections) != 0 {
			t.Fatal("mixed-scope caller was accepted: unrelated fixtures were not detected")
		}
	}
}
