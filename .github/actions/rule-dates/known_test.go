package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// TestCheckKnowsRulesOnLongLivedBranches builds main, an epic and a feature branch the way CI fetches them.
func TestCheckKnowsRulesOnLongLivedBranches(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("GIT_CONFIG_GLOBAL", filepath.Join(dir, "gitconfig"))
	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	gitIn := func(date string, args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-c", "user.name=t", "-c", "user.email=t@t"}, args...)...)
		cmd.Dir = dir
		cmd.Env = append(os.Environ(), "GIT_AUTHOR_DATE="+date+"T12:00:00Z", "GIT_COMMITTER_DATE="+date+"T12:00:00Z")
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v\n%s", args, err, out)
		}
	}
	// Each branch adds to its own file, so the merges never conflict.
	add := func(date, name, rule string) {
		t.Helper()
		f, err := os.OpenFile(filepath.Join(dir, "constitution", name), os.O_APPEND|os.O_WRONLY, 0o644)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := f.WriteString(rule + "\n"); err != nil {
			t.Fatal(err)
		}
		f.Close()
		gitIn(date, "add", "-A")
		gitIn(date, "commit", "-q", "-m", "docs: rules")
	}
	// fetched mirrors the branches into refs/remotes/origin/, as checkout with fetch-depth 0 does.
	fetched := func() {
		for _, b := range []string{"main", "epic/x", "epic/a", "feat/old", "feat/dup"} {
			if exec.Command("git", "-C", dir, "rev-parse", "-q", "--verify", "refs/heads/"+b).Run() != nil {
				continue
			}
			gitIn("2026-12-24", "update-ref", "refs/remotes/origin/"+b, "refs/heads/"+b)
		}
	}
	// pr makes the working tree the synthetic merge of head into base, as refs/pull/N/merge is.
	pr := func(base, head string) {
		gitIn("2026-12-24", "checkout", "-q", "--detach", base)
		gitIn("2026-12-24", "merge", "-q", "--no-edit", head)
	}
	known := "refs/remotes/origin/main refs/remotes/origin/epic/"
	check := func(args ...string) (int, string) {
		var out bytes.Buffer
		code := run(append([]string{"check", "-today", "2026-12-24"}, args...), dir, &out, &out)
		return code, out.String()
	}

	gitIn("2026-12-01", "init", "-q", "-b", "main")
	if err := os.MkdirAll(filepath.Join(dir, "constitution"), 0o755); err != nil {
		t.Fatal(err)
	}
	for i, name := range []string{"main.md", "epic.md", "feat.md"} {
		if err := os.WriteFile(filepath.Join(dir, "constitution", name), []byte("- **P-"+string(rune('1'+i))+"** 2026-12-01 · Base.\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	gitIn("2026-12-01", "add", "-A")
	gitIn("2026-12-01", "commit", "-q", "-m", "docs: rules")
	gitIn("2026-12-01", "branch", "epic/x")
	gitIn("2026-12-01", "branch", "feat/old")
	gitIn("2026-12-02", "checkout", "-q", "feat/old")
	add("2026-12-02", "feat.md", "- **P-9** 2026-12-02 · Old branch rule.")
	gitIn("2026-12-10", "checkout", "-q", "epic/x")
	add("2026-12-10", "epic.md", "- **P-5** 2026-12-10 · Epic rule.")
	gitIn("2026-12-23", "checkout", "-q", "main")
	add("2026-12-23", "main.md", "- **P-4** 2026-12-23 · Main rule.")
	gitIn("2026-12-24", "checkout", "-q", "epic/x")
	add("2026-12-24", "epic.md", "- **P-6** 2026-12-24 · More epic work.")
	fetched()

	pr("epic/x", "main")
	if code, out := check("-base", "epic/x", "-known", known, "-exclude", "refs/remotes/origin/epic/x"); code != 0 {
		t.Fatalf("main → epic exit %d: %s", code, out)
	}
	if code, out := check("-base", "epic/x"); code != 1 || !strings.Contains(out, "P-4 is new but dated 2026-12-23, before the base's last commit on 2026-12-24") {
		t.Fatalf("main → epic with nothing known exit %d: %s", code, out)
	}

	// The sync lands on the epic; then the epic goes to main.
	gitIn("2026-12-24", "checkout", "-q", "epic/x")
	gitIn("2026-12-24", "merge", "-q", "--no-edit", "main")
	fetched()
	pr("main", "epic/x")
	if code, out := check("-base", "main", "-known", known, "-exclude", "refs/remotes/origin/main"); code != 0 {
		t.Fatalf("epic → main after a sync exit %d: %s", code, out)
	}
	if code, out := check("-base", "main"); code != 1 || !strings.Contains(out, "P-5 is new but dated 2026-12-10") {
		t.Fatalf("epic → main after a sync with nothing known exit %d: %s", code, out)
	}

	pr("epic/x", "feat/old")
	if code, out := check("-base", "epic/x", "-known", known, "-exclude", "refs/remotes/origin/epic/x"); code != 1 || !strings.Contains(out, "P-9 is new but dated 2026-12-02") {
		t.Fatalf("old feature branch exit %d: %s", code, out)
	}

	gitIn("2026-12-24", "checkout", "-q", "main")
	add("2026-12-24", "main.md", "- **P-7** 2026-12-05 · Backdated, pushed to main.")
	fetched()
	if code, out := check("-base", "main^", "-known", known, "-exclude", "refs/remotes/origin/main"); code != 1 || !strings.Contains(out, "P-7 is new but dated 2026-12-05") {
		t.Fatalf("backdated push to main exit %d: %s", code, out)
	}

	// The same ID on an epic with another added date does not make a backdated copy known.
	gitIn("2026-12-24", "checkout", "-q", "-b", "epic/a", "main")
	add("2026-12-24", "epic.md", "- **G-X-5** 2026-12-10 · On epic/a.")
	gitIn("2026-12-24", "checkout", "-q", "-b", "feat/dup", "main")
	add("2026-12-24", "feat.md", "- **G-X-5** 2026-12-01 · Backdated copy.")
	fetched()
	pr("main", "feat/dup")
	if code, out := check("-base", "main", "-known", known, "-exclude", "refs/remotes/origin/main"); code != 1 || !strings.Contains(out, "G-X-5 is new but dated 2026-12-01") {
		t.Fatalf("backdated copy of a known ID exit %d: %s", code, out)
	}

	for _, args := range [][]string{{"-known", "--bogus"}, {"-known", "origin/main"}, {"-exclude", "main"}} {
		if code, out := check(append([]string{"-base", "main"}, args...)...); code != 2 || !strings.Contains(out, "starting with refs/") {
			t.Fatalf("check %v exit %d: %s", args, code, out)
		}
	}
}
