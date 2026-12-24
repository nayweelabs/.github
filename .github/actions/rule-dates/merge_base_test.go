package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// TestCheckJudgesANewRuleAgainstTheMergeBase builds a main → epic merge the way CI checks it out.
func TestCheckJudgesANewRuleAgainstTheMergeBase(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("GIT_CONFIG_GLOBAL", filepath.Join(dir, "gitconfig"))
	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	path := filepath.Join(dir, "constitution", "tech-stack.md")
	gitIn := func(date string, args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-c", "user.name=t", "-c", "user.email=t@t"}, args...)...)
		cmd.Dir = dir
		cmd.Env = append(os.Environ(), "GIT_AUTHOR_DATE="+date+"T12:00:00Z", "GIT_COMMITTER_DATE="+date+"T12:00:00Z")
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v\n%s", args, err, out)
		}
	}
	write := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	commit := func(date string) {
		t.Helper()
		gitIn(date, "add", "-A")
		gitIn(date, "commit", "-q", "-m", "docs: rules")
	}
	check := func(args ...string) (int, string) {
		var out bytes.Buffer
		code := run(append([]string{"check", "-today", "2026-12-24"}, args...), dir, &out, &out)
		return code, out.String()
	}

	gitIn("2026-12-20", "init", "-q", "-b", "main")
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	write("constitution/tech-stack.md", "- **P-1** 2026-12-20 · One.\n")
	commit("2026-12-20")
	gitIn("2026-12-20", "branch", "epic/topic")
	write("constitution/tech-stack.md", "- **P-1** 2026-12-20 · One.\n- **P-2** 2026-12-23 · Two, added on main.\n")
	commit("2026-12-23")
	gitIn("2026-12-24", "checkout", "-q", "epic/topic")
	write("other.txt", "epic work\n")
	commit("2026-12-24")
	// The working tree is the synthetic merge of main into the epic, as refs/pull/N/merge is.
	gitIn("2026-12-24", "merge", "-q", "--no-edit", "main")

	if code, out := check("-base", "epic/topic^1", "-head", "main"); code != 0 {
		t.Fatalf("main → epic merge exit %d: %s", code, out)
	}
	// A push, with no head, still compares with the base's own day.
	if code, out := check("-base", "epic/topic^1"); code != 1 || !strings.Contains(out, "P-2 is new but dated 2026-12-23, before the base day 2026-12-24") {
		t.Fatalf("push check exit %d: %s", code, out)
	}

	gitIn("2026-12-24", "checkout", "-q", "-b", "feat/rule", "epic/topic")
	write("constitution/tech-stack.md", "- **P-1** 2026-12-20 · One.\n- **P-2** 2026-12-23 · Two, added on main.\n- **P-3** 2026-12-22 · Three, backdated.\n")
	commit("2026-12-24")
	if code, out := check("-base", "epic/topic", "-head", "feat/rule"); code != 1 || !strings.Contains(out, "P-3 is new but dated 2026-12-22, before the base day 2026-12-24") {
		t.Fatalf("backdated branch rule exit %d: %s", code, out)
	}
}
