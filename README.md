# nayweelabs/.github

The org's shared workflows: the release pipeline, the rule-date check (G-CON-8), and `downstream`, the sold products' tests on a shared part's pull request (V-12). A merge to `main` releases by itself (V-7): nobody tags by hand.

## How it works

1. A pull request is squash-merged into `main` (G-GIT-5). Its title is the commit subject, so it is a Conventional Commit.
2. The product's `release.yml` runs on that push. It runs the product's own `ci.yml` first; a red test means no release.
3. It then calls `.github/workflows/release.yml` from this repository, which:
   - finds the highest `vX.Y.Z` tag behind `main` (rc and other tags are ignored);
   - reads the commit subjects since then, and bodies for `BREAKING CHANGE:`;
   - picks the next version by V-3 (table below), or stops when nothing is due;
   - checks the version file, when the product has one (V-6);
   - pushes one annotated tag `vX.Y.Z` (V-2);
   - builds and publishes the GitHub release in the same run, with the commit subjects grouped by type as notes.

A tag pushed with `GITHUB_TOKEN` starts no other workflow, so everything happens in this one run.

| Commit since the last tag | Release |
|---|---|
| `!` after the type or scope (`feat!:`, `fix(cli)!:`), or a `BREAKING CHANGE:` line in the body | MAJOR (MINOR in `v0.x`) |
| `feat` | MINOR |
| `fix`, `perf`, `revert` | PATCH |
| `docs`, `chore`, `style`, `test`, `ci`, `build`, `refactor`, or not Conventional | none |

The highest one wins. No tag yet: the first release is `v0.1.0`.

- `perf` is a patch: users get a faster product, which is a change they can see.
- `refactor` is no release: by its meaning nothing changes for users. If it does, it is a `fix` or `feat`.
- `revert` is a patch: it takes back something users already have.
- A breaking change in `v0.x` is a minor, by V-3: `v0.5.0` goes to `v0.6.0`, not `v1.0.0`.
- A Go module going to `v2.0.0` or above must also change its module path to `.../v2` in that pull request.

The script is `.github/scripts/next-version.sh`. Test it with `bash .github/scripts/next-version_test.sh`.

## Inputs

| Input | Default | What it does |
|---|---|---|
| `build` | `none` | `goreleaser` runs `goreleaser release --clean`; `script` runs `script`; `none` makes the tag and the release only |
| `script` | | The command for `build: script`. It runs after the tag is pushed, with `TAG` set, before the release is published |
| `version-file` | | A file that repeats the version (V-6). The release stops when it differs |
| `go-version-file` | `go.mod` | The Go version for goreleaser |
| `node-version` | | A Node version to set up before the build (kanban-app's goreleaser builds the UI) |
| `node-version-command` | | A command, run in the checkout, that prints the Node version to set up, for a version kept where `setup-node` cannot read it, such as a Dockerfile `ARG` (e-designer's `sh docker/node-major.sh`). Give it or `node-version`, not both |
| `rc` | `false` | Make a release candidate `vX.Y.Z-rc.N` instead |
| `image` | `false` | Also build the product's container image after the release and push it (below) |
| `image-name` | `ghcr.io/<owner>/<repo>` | The image, registry and owner included: the one setting that names it. Left empty, it follows the repository, so a renamed org or repository renames the image with nothing to edit |
| `image-target` | `run` | The Dockerfile target the image is built from |
| `image-version-arg` | | A build argument that receives the tag, so the binary in the image prints it (V-5) |
| `help` | `help` | The help words after the binary, as hubman's catalog gives them, for `help.json` (below); `-o json` is added |

Secret: `GO_PRIVATE_TOKEN`, optional. A read-only token (Contents: read) for the org's private Go modules, such as ui-kit and mankit; it is an org secret, passed with `secrets: inherit`. With it, `go` and goreleaser fetch `github.com/ElderlyGate/*` over HTTPS (`GOPRIVATE` is set). Without it, a product that imports a private module fails to build.

Secret: `NW_READ_APP_KEY`, optional, with the variable `NW_READ_APP_CLIENT_ID`. The org's read-only app (below, private-go): both the release and the image job read the org's private repositories with a token that lives for the job only.

Outputs: `version`, the tag that was released, or empty; `image`, the image pushed without a tag, or empty.

## help.json and logo.svg

docs.naywee.com draws each version's pages from its release's `help.json`. With `build: goreleaser`, after the release is published, the step `.github/actions/help-assets`:

1. takes the binary goreleaser built for the machine the release runs on (`dist/artifacts.json`);
2. runs `<binary> <help> -o json`, and keeps the output only if it is help (`kind: Help`) whose version is this tag;
3. attaches it to the release as `help.json`, and `logo.svg` from the repository's root when the product has one.

A product that gives no help as data, or help of another version, releases as before: the log says why, and nothing fails. The rules are `.github/scripts/help-assets.sh` and `help-binary.sh`; test them with `bash .github/scripts/help-assets_test.sh`.

An earlier release gets its `help.json` the same way, from its own linux/amd64 archive: copy `templates/help-assets.yml` into the product, then Actions › help-assets › Run workflow with the tag. It calls `.github/workflows/help-assets.yml`. Deleting the asset takes that version off the site.

## The image

With `image: true`, a job after the release builds the Dockerfile at the repository's root, target `image-target`, for linux/amd64 and linux/arm64, and pushes it as `<image-name>:<version>`, the version as the archives name it (`7.0.1`, no `v`), and `<image-name>:latest`. A release candidate is pushed under its version only, never `latest` (V-8). OCI labels name the source, the commit and the tag. The tag rule is `.github/scripts/image-tags.sh`; test it with `bash .github/scripts/image-tags_test.sh`.

It pushes with the job's own `GITHUB_TOKEN`, no personal token, so the calling job grants `packages: write` beside `contents: write`. The shared workflow asks for no permission itself for that job: asking would fail every caller that does not grant it. The job runs where the release does (`runner`, else `RELEASE_RUNNER`): the org's eg-linux has buildx and QEMU for linux/amd64 from the constitution's `infrastructure-setup/runner-linux.sh`, and GitHub's `ubuntu-latest` has both.

A new org package is private by GitHub's default; check it on the package page after the first release. A private one needs `docker login ghcr.io` with a token that can read packages. Making it public is a visibility setting on the package's page on GitHub; nothing here changes.

## Private repositories: private-go

Every repository of the org is private (owner, 22 Dec), so a private product reading a private Go library, such as `go.naywee.com/rule-kit`, is normal. CI and Docker builds read them through an org-owned GitHub App with short-lived tokens, never a personal token: the app has Contents read-only and is installed on the private repositories that are read. The org variable `NW_READ_APP_CLIENT_ID` names it and the org secret `NW_READ_APP_KEY` (private repositories only) holds its key.

The action `.github/actions/private-go`:

1. makes a token for the app's installation on `nayweelabs`, with `actions/create-github-app-token`; its own step after the job revokes it when the job ends, pass or fail;
2. sets, for the rest of the job, `GOPRIVATE=go.naywee.com` (added to one already set), which also keeps those modules off the proxy and the checksum database; `go.sum` still checks them;
3. makes git read `https://github.com/nayweelabs/` with the token, through `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_n` and `GIT_CONFIG_VALUE_n` in the job's environment: no git config file is written, and the token is masked in logs;
4. gives the token as its output `token`, for a Docker build.

| Input | Default | What it does |
|---|---|---|
| `client-id` | | The app's Client ID: `${{ vars.NW_READ_APP_CLIENT_ID }}`. Required |
| `private-key` | | The app's key: `${{ secrets.NW_READ_APP_KEY }}`. Required |
| `repositories` | every repository the app is installed on | The repositories the token may read, comma separated, without the owner |

In a job that builds Go:

```yaml
- uses: nayweelabs/.github/.github/actions/private-go@main
  with:
    client-id: ${{ vars.NW_READ_APP_CLIENT_ID }}
    private-key: ${{ secrets.NW_READ_APP_KEY }}
    repositories: some-library
- uses: actions/setup-go@v6
- run: go test ./...
```

In a Docker build, the token goes in as a build secret, never a build argument, so it stays out of the image and its history:

```yaml
- id: go
  uses: nayweelabs/.github/.github/actions/private-go@main
  with:
    client-id: ${{ vars.NW_READ_APP_CLIENT_ID }}
    private-key: ${{ secrets.NW_READ_APP_KEY }}
- uses: docker/build-push-action@<sha>
  with:
    secrets: gotoken=${{ steps.go.outputs.token }}
```

With plain `docker build`, pass it from the environment: `GOTOKEN=${{ steps.go.outputs.token }} docker build --secret id=gotoken,env=GOTOKEN .`. The Dockerfile sets the same git rule inside that one `RUN` only:

```dockerfile
RUN --mount=type=secret,id=gotoken \
    GOPRIVATE=go.naywee.com \
    GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="url.https://x-access-token:$(cat /run/secrets/gotoken)@github.com/nayweelabs/.insteadOf" \
    GIT_CONFIG_VALUE_0=https://github.com/nayweelabs/ \
    go mod download
```

The shared release does both by itself when the caller passes `secrets: inherit`: with `NW_READ_APP_KEY` set, the release job runs `private-go` before goreleaser, and the image job gives the image action the token (its input `go-token`), which the build gets as the secret `gotoken`.

## The version file (V-6)

The pipeline never commits to `main`, so it cannot write a new version into a file. The best way is to **drop the file**: the tag is the source of truth (V-1), the build stamps the tag into the binary (V-5), and with no file repeating the version, V-6 has nothing to check.

Until a product has dropped its file, set `version-file`. Then the pull request that brings a `feat` or `fix` also sets the file to the version it will release. If it does not, the release stops with a clear message: merge a pull request `chore: set VERSION to X.Y.Z`, and the release follows that merge, with the commits from both.

## Adopting it in a product

1. Copy the template that fits into `.github/workflows/release.yml`, replacing the tag-triggered one.
2. Give `ci.yml` the `workflow_call` trigger and remove its `push: main` trigger, since `release.yml` now runs it on `main`.
3. A goreleaser product sets `release: prerelease: auto` in `.goreleaser.yaml`, so an rc is a pre-release (V-8).
4. A product that imports the org's private Go modules passes `secrets: inherit` to both jobs (the templates do) and gives its `ci.yml` the "private Go modules" step from `templates/ci-go.yml`.

| Template | For |
|---|---|
| `templates/release-go.yml` | Go products with goreleaser |
| `templates/release-library.yml` | A library: tag and notes, no binaries |
| `templates/release-docs.yml` | Docs only, like the org constitution: no tests |
| `templates/ci-go.yml` | A Go product with no `ci.yml` yet |
| `templates/rule-dates.yml` | Every repository with a constitution: the rule-date check (G-CON-8) |

## What the owner sets up

- Create the private repository `nayweelabs/.github` and push this one.
- In this repository: Settings, Actions, General, Access: "Accessible from repositories in the 'nayweelabs' organization". Without it, other repositories cannot call the workflow or its action.
- In each product, or for the org: Settings, Actions, General, Workflow permissions. The workflow asks for `contents: write` itself, so "Read repository contents" as default is fine, but the org must not forbid write.
- The tag ruleset must let GitHub Actions create `v*` tags. It already protects them from update and deletion.

## Release candidate

1. Merge the pull requests with `[skip release]` in the merge commit message (in the body, not the title), so `main` holds the changes without a release.
2. Actions, release, Run workflow on `main`, tick `rc`. It tags `vX.Y.Z-rc.1` and publishes a pre-release. Run it again after more merges for `rc.2`.
3. Run it without `rc`, or merge the next pull request, and `vX.Y.Z` is released.

## Skip a release

Put `[skip release]` in the merge commit message. The tests still run; the commits wait and are released with the next merge that is not skipped.

## A failed run

A run that stops after pushing the tag can be run again: it finds the tag on the same commit and goes on to publish the release. A release that already exists is never made twice.

## Rule dates (G-CON-8)

Every constitution rule says when it was added and when its text last changed:

```
- **G-CON-1** 2026-10-27 · changed 2026-10-28 · The constitution is the source of truth.
```

A rule changed on the day it was added shows only that day (`OmitSameDayChanged` in `rules.go` holds that choice).

`.github/workflows/rule-dates.yml` runs on every pull request and every push to `main`, comparing with the pull request's base or the commit before the push. It fails a rule without a date, a new rule dated before the base's last commit, a text change whose changed date is not later than the one before (or today), a changed date moved while the text stayed, a moved added date, a rule dropped instead of marked `Removed.`, a reused removed ID, and a list item that opens with a bold rule ID but is not written `- **ID** <date> · <text>` at the start of a line. A rule is not new when the same ID with the same added date is already on the default branch or an `epic/` branch, other than the branch being checked: it was checked where it landed. So the pull request that merges `main` into an epic, or an epic into `main`, passes. The push to `main` after a squash merge whose epic branch is already deleted can still fail, as it did before. A file with no rule IDs at the base is exempt from the new-rule date: that one-time backfill keeps the real dates. Any change to a rule's words is a text change, a re-wrap or an added space inside a line too; only trailing spaces and line endings are ignored. To adopt it, copy `templates/rule-dates.yml` into the repository; the org constitution passes `files: tech-stack.md`.

The checker is a small Go program in `.github/actions/rule-dates`; `go run . help` there shows its commands. `backfill` dates every rule once from git: added is the first commit on `main` holding the ID, changed is the last commit that changed its text. It shows the lines it would change; `-write` writes them. Test it with `go test ./...` in that folder.

## Downstream (V-12)

`.github/workflows/downstream.yml` runs each sold product's tests against a shared part's pull request (mankit, contracts, ui-kit, rule-kit), before it merges:

1. It reads the sold products from the constitution's `product-lines.yaml`, the keys under `products:`; the product `designer` is the repository `nayweelabs/designer`. A missing file, a missing `products:` key, or entries it can't read (another indent than two spaces, a list) fail the check; only a `products:` with no entries, commented-out ones aside, is no products.
2. For each, it checks out the product's `main` and the pull request's head, and points the product at the head:
   - Go: `go mod edit -replace <module>=<head>` and `go mod tidy`, in each of the product's `go.mod` folders that requires the module path the head's `go.mod` names. A head that changed the major path (`/v6`) is not used by the product: it passes, and the summary says "new major path; <product> stays on v<N>".
   - npm: the dependency named as the head's `package.json` names itself, in the product's `dependencies`, `devDependencies`, `peerDependencies` or `optionalDependencies`, is set to `github:<owner>/<repo>#<head sha>`, and the lockfile follows it.
3. It sets the product up, as its own step: `pnpm install` when it has a `package.json`, and `go mod download` in each module.
4. It runs the product's tests: `pnpm check` when its `package.json` has a `check` script, else `go vet` and `go test` in each module. A product that uses the part in neither way passes, and the summary says so.
5. The verdict reads the pointing, the set-up and the tests apart:
   - The pointing or the tests red fail the check, each in its own words: a head that removed a package makes `go mod tidy` fail while pointing, before any test runs.
   - When the pull request's title is breaking, they do not: the summary names each red product, which keeps its old pin, and says "a card is needed for <product>'s move; the seat that merges this makes it". Cards are made by hand: the workflow makes none, the app is read-only.
   - A failed set-up fails the check even under a breaking title, as "could not set up <product>": it is the runner's or the network's fault, not the change's.
   - Breaking is only the title's `!` (`feat!:`, `fix(api)!:`): the title is the squash subject. A `BREAKING CHANGE:` line in the body is not read, unlike in `next-version.sh`.

| Input | Default | What it does |
|---|---|---|
| `dependencies` | `contracts,mankit,rule-kit,ui-kit` | The org's repositories a product fetches besides itself and the part, comma separated, without the owner |
| `ref` | `main` | The ref of `nayweelabs/.github` whose script the jobs run. A caller sets it to the same sha it pins in `uses:` |

Secret: `NW_READ_APP_KEY`, required, with the variable `NW_READ_APP_CLIENT_ID` (private-go, above). The token reads `constitution`, each product, the part and `dependencies`.

A product's own conventions, with the fallbacks: `docker/node-major.sh` prints the Node major its image builds on, else Node is `lts/*`; `pnpm check` is its web tests, else the Go modules' `go vet` and `go test` run, and a product with neither fails.

Not yet proven on the runner: pnpm fetching a private npm git head (`github:<owner>/<repo>#<sha>`) through the `insteadOf` token rule. The first ui-kit caller proves it.

In a shared part, as `.github/workflows/downstream.yml`:

```yaml
name: downstream
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review, edited]
jobs:
  downstream:
    if: github.event.pull_request.draft == false && (github.event.action != 'edited' || github.event.changes.title != null)
    concurrency: { group: downstream-${{ github.event.pull_request.number }}, cancel-in-progress: true }
    uses: nayweelabs/.github/.github/workflows/downstream.yml@0123456789abcdef0123456789abcdef01234567 # v1.2.3
    with:
      ref: 0123456789abcdef0123456789abcdef01234567
    secrets: inherit
```

`edited` runs it again when the title changes, so marking a change breaking is seen; an edit of the body only is skipped. The concurrency is on the job, so a skipped body edit never cancels a running check; a new push cancels the older run of the same pull request. The rules are `.github/scripts/downstream.sh`; test them with `bash .github/scripts/downstream_test.sh`.

## License

Elastic License 2.0 (ELv2), see [LICENSE](LICENSE).
You may use, copy and change this code. You may not offer it as a hosted or managed service,
and you may not remove or get around its license keys.

Versions released before this license was added carried no license: all rights reserved.
