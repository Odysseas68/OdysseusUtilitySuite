---
name: ous-release-manager
description: Prepare the OUS release ZIP, publish the Git commit and annotated tag, or publish the GitHub Release in three separately approved phases.
---

# OUS Release Manager

Follow [AGENTS.md](../../../AGENTS.md) and perform only the authorized phase and actions. One approval can cover all named actions in a phase. Stop on an unexpected change, failed check, conflicting tag or release asset, or unresolved release blocker. Report the exact state reached, preserve existing work and artifacts, and resolve the blocker before advancing. Published releases are immutable. Corrections require a new approved version.

Apply the [WTF and SavedVariables exclusion](../../../AGENTS.md#wtf-and-savedvariables-exclusion) during release preparation, packaging, and verification. Keep file selection and verification within the authorized source tree and release artifacts.

## Reuse validation

Successful checks remain valid until relevant inputs or implementation change. Repeat only checks justified by a change, failure, unexpected result, or concrete risk. Reuse earlier regression and acceptance evidence during publication, along with the approved ZIP. Scope runtime checks to affected clients and functionality. A client-exclusive change does not automatically require runtime testing on the other client. Test shared changes proportionately across supported clients. Keep operator-reported native acceptance distinct from offline results and record untested limits.

## Phase 1 — Release preparation

1. Confirm the operator-approved version, build date, and scope. Follow the [SemVer policy](../../../AGENTS.md#versioning-policy). Preserve client Interface declarations, loading annotations, and unrelated work. Update production databases only when explicitly requested.
2. Synchronize the TOC version and `X-Build-Date`, OUS2 General's existing TOC-driven metadata, the repository and in-game changelogs, and relevant documentation. Preserve changelog history and keep player-facing notes concise and scoped to the evidence.
3. Review the release diff, run `git diff --check`, and validate the changes with targeted syntax, regression, compatibility, and metadata checks as applicable.
4. Use the existing packager from the repository root. Run `python -B Tools/package_release.py --dry-run` and stage the production tree with `python -B Tools/package_release.py` after the dry run passes. For archive-only work, reuse the validated staging inputs. Resolve the inventory from direct TOC entries, transitive XML dependencies, embedded libraries, the approved asset list, and the legal-document allowlist. Preserve the original TOC bytes and verify the universal package retains Retail and Forever loading annotations. Investigate inventory surprises and review new assets before including them.
5. Reuse [dependency and licensing evidence](../../../Documentation/THIRD_PARTY_DEPENDENCIES.md) when dependencies and distribution conditions remain unchanged. For changed inputs, verify version-specific terms and record obligations and uncertainties. Preserve upstream notices, license texts, and attribution. An unresolved uncertainty requires a release-specific operator decision. Known redistribution prohibitions or incompatible terms block publication.
6. Build a temporary ZIP under `release/` from the staged tree. Use one `OdysseusUtilitySuite/` root, exact path case, forward slashes, deterministic ordering, and fixed release-derived timestamps and metadata. Reject duplicates, unsafe paths, and external links or reparse traversal. Verify ZIP CRCs, exact manifest membership, file counts, sizes, and SHA-256 hashes against staging and source. Promote only after validation to a new versioned filename. Preserve all prior packages and record the ZIP and manifest paths and SHA-256 values, inventory, and compressed and uncompressed sizes.
7. Record existing scoped acceptance and obtain an operator smoke test where appropriate before advancement. Stop for operator approval of Phase 2.

Distribute only the approved production inventory. Exclude Git metadata, `AGENTS.md`, `Documentation/` including research, repository README and changelog, tools, scripts, tests, probes, local settings, backups, temporary files, release outputs, and the staging manifest. Keep research local and Git-ignored.

Production deployment has a separate operator approval boundary. Prefer standalone Windows PowerShell outside Codex for approved production execution from the canonical checkout. Follow [Deployment Manager guidance](../../../Tools/README.md#ous-deployment-manager), keep the exact reviewed plan checks, and retain production evidence locally. Production success and native acceptance leave publication subject to its own approval. Apply the [operator-managed retention policy](../../../AGENTS.md#temporary-workspace-retention). Retain one verified previous runtime installation snapshot per client under normal completed operations. Use historical verified ZIPs for older published releases. Preserve extra components for unresolved operations and obtain explicit approval before retiring any exact path. The current manager retains full backup and original trees. Runtime-only retention, identical-package no-op handling and recovery simplification are future work. Development and packaging work do not trigger production recovery backups.

## Phase 2 — Git publication

1. Check repository status once. Confirm the expected branch, HEAD, origin and empty index. Fetch the intended branch once and check that the proposed push will be a fast-forward with only the intended release changes. Confirm the version tag is absent locally and remotely and the package still has its approved identity.
2. Stage only the exact intended paths. Exclude local research, diagnostics, tests, packages, and other local artifacts. Review the staged diff once and run `git diff --cached --check`. Confirm that the staged changes match the approved scope and production payload. Reuse Phase 1 evidence for unchanged files and allow only verified existing Git text normalization between package bytes and Git blobs.
3. Commit the reviewed release and confirm only the approved commit will be pushed. Push only the intended branch, then create an annotated version tag explicitly targeting that commit and push only that tag. Disable automatic tag following. Do not force-push, rewrite history, or overwrite tags.
4. Verify the remote branch commit, annotated tag object and peeled target in one final pass. Report the commit, tag and final worktree and tracking status. Stop for operator approval of Phase 3.

## Phase 3 — GitHub publication

1. Verify the approved ZIP identity and the existing remote annotated tag and commit. Check for conflicting public releases, authenticated drafts, and assets before creating anything.
2. Create a draft on the existing tag using the committed changelog and verified client compatibility. Retain the release ID to find the same draft if tag lookup cannot see it. Upload the approved ZIP without overwriting any asset. Download the draft asset and verify the filename, size, and SHA-256 before publishing.
3. Publish as a stable release and mark it latest unless the operator approved a different status. Verify the public release once for the expected tag, title, notes, status, and asset. Download the ZIP without authentication and verify its size and SHA-256 against approval.
4. Return the release and direct download URLs, release and asset IDs, status, and verified download hash. On failure report whether the release is still a draft or published and whether the asset exists. Do not recreate the release or overwrite assets to recover.
