# Dura fork: read this with /CLAUDE.md

This checkout is **DuraComposites/DocGen**, Dura Composites' fork of Portwood. The root `CLAUDE.md` is Portwood's.

- Its technical sections still apply: the merge-tag paths, zero-heap PDF, managed-package rules and the release checks.
- Its **"How this project runs"** section is Portwood's own process and **does not apply here**. Fixing things and opening pull requests is normal in this fork.
- `.github/CONTRIBUTING.md` is the process for this fork. Follow it.

## Where things go

- Remotes: `origin` is DuraComposites/DocGen and `upstream` is Portwood-Global-Solutions/Portwood.
- Pull requests go to `DuraComposites/DocGen` `main`. **Never open a pull request, issue or comment on Portwood's repository unless the user asks for that specific one.** It's a public action under Dura's name.
- `main` is PR-only, and only the `docgen-maintainers` team can merge. Don't try to push to it.
- Merge with merge commits; squash and rebase are switched off.
- Never delete a branch that has an open Portwood pull request. Deleting it closes that pull request.

## Rules for changes

- Add `Modified by Dura Composites Ltd.` near the top of any Portwood file you change, as a comment in that file's syntax (Apache-2.0 §4(b)). Add it once per file.
- Add a row to "Changes from Portwood" in `.github/README.md` for every behaviour change.
- `UserGuide.md` is generated from `docs/knowledgebase/` (articles + `guide.json`) by `npm run guide:build`. Never edit it by hand; CI runs `npm run guide:check`.
- The repository is public. Never commit customer data, real drawings, org IDs, usernames or credentials.
- The product is **DocGen**. Nothing this fork ships may say Portwood or use Portwood's logo, links or support addresses. After merging any Portwood code (a release or a fix), run `node scripts/dura/rebrand.mjs`, then fix the links it lists. Portwood's name stays only in the licence, attribution, Portwood's own history and these fork docs.
- Packaging: DocGen is the managed 2GP package `DocGen` in the `prod` Dev Hub, namespace `duracomp`. `duracomp` is Dura's shared namespace, so other Dura packages can join it later; DocGen's component names are taken within it.
    - **Build only from merged code, with `npm run package:build`** (`scripts/dura/build-package.mjs`). It refuses unless you are on `main`, HEAD equals `origin/main` after a fetch and the working tree is clean, then runs `sf package version create --package DocGen --installation-key-bypass --code-coverage --wait 240 --target-dev-hub prod`. **Never build from a feature branch** and never run that `sf` command by hand: 1.2.0 was built from `feat/esign-round2` before #16 merged. `npm run package:build -- --dry-run` runs the checks only. Betas install only in sandboxes and scratch orgs.
    - **Test betas in a scratch org, not SBX, wherever you can.** A beta can't be upgraded: to put a later build or the promoted version on an org, you must uninstall the beta first, which deletes DocGen's data there, and anything built on DocGen (flows, fields, layouts) can block the uninstall. Use SBX only for what a scratch org can't test properly, mainly email sending through Dura's real email setup. Otherwise install only promoted versions in SBX.
    - The build adds the new alias to `sfdx-project.json` on `main`; the script prints it and checks `force-app` kept `"default": true`. Move that change to a branch and record it in a small PR, as #13 did.
    - **Never promote a version** (`sf package version promote`) unless Nathan asks for that version. Promoting freezes its API names for good.
    - `sf package create` and `sf package version create` rewrite `sfdx-project.json`. Check the `force-app` entry afterwards and keep `"default": true`.
    - `agentforce-ext` is a plain source folder, not a package. Portwood ships it as a separate extension; we don't package it.
    - `guide.json` takes its release alias (`release.packageAlias`) from `sfdx-project.json`. It points at DocGen 1.2.0 (`DocGen@1.2.0-3`). Move it to each newly promoted version.
    - After each promotion, add the version to "DocGen releases" at the top of `CHANGELOG.md` (Id, install link, date, what's new), tag the build commit `docgen-vX.Y.Z` and create a GitHub release from that entry.

## Windows

- **Running `sf` by hand:** use PowerShell, not Git Bash. Under Git Bash, `sf` exits 1 even when it succeeds.
- **The QA shell scripts** (`setup-org.sh`, `fixtures/deploy.sh`) source `scripts/qa/lib/windows-shim.sh`, which fixes that and a missing `python3`. Run them from Git Bash, e.g. `./scripts/qa/setup-org.sh docgen-verify --create --days 7 --hub prod`.
- **`npm run qa`** works on Windows: `scripts/qa/lib/sf.mjs` runs the CLI's `run.js` with node there.
- **Testing signing by hand:** after `setup-org.sh`, run `./scripts/qa/setup-signing-site.sh <org>` (Site at /sign, guest permission set, settings URL, drawing-approval demo). It prints a guest signing link.
- **Dura's Dev Hub** is the sf alias `prod`.
