# Signing — what is signed, by whom, and what is not

## The updates: signed by the project, checked by the program

Every release carries `SHA256SUMS` (the sha256 of every file of the release) and `SHA256SUMS.sig`, an **Ed25519**
signature over it made by the release workflow (`.github/workflows/release.yml`, `packaging/release-files.mjs`) with
the project's update-signing key. The key's private half is a secret of the repository's **`release` environment**,
given to that one step only, and only for a published release; its public half is in the program
(`src/update/release.ts`, `UPDATE_KEYS`). An installed copy installs an update only when:

1. the signature verifies against a key in `UPDATE_KEYS`;
2. `manifest.json` and every downloaded file match their line in the signed list;
3. the version is newer than its own.

Anything else is refused and the reason is shown on the owner's «Ενημερώσεις» page. The workflow refuses to sign with a
key the program does not hold. To change keys: add the new public key to `UPDATE_KEYS` in a release signed with the old
one; sign with the new one from the next release on.

**The `release` environment** (Settings → Environments, kept by the maintainers): deployments only from tags `v*`, and
`UPDATE_SIGNING_KEY` as its secret — not as a repository secret. It has no required reviewer (since 23/12/2026): the
owner's yes comes before the release is published, and publishing it starts the signing. A run of the
workflow by hand builds the installers and keeps them with the run, **unsigned**: it never reaches the key, and no
installed copy would take its files as an update.

**Testing updates from a private copy of the repository.** GitHub answers a private repository's releases only with a
login: the program then reads a read-only token from `KARTA_UPDATE_TOKEN` in its environment and sends it to
`api.github.com` only (never to the file host a download is redirected to; never logged). The public repository needs
none, and an installed copy has none.

## The installers

The Mac app is signed with the project's Apple certificate; there is no Windows code-signing certificate (a cost the
project does not carry for now). So:

- **macOS:** from 0.1.6 the app is signed with the project's Apple Developer ID (team `5HL6L6577U`) and checked by Apple,
  with Apple's answer stapled onto it, so it opens without «Open Anyway». The Node.js runtime inside keeps its own
  signature (Node.js Foundation).
- **Windows:** the installer and the small starter are unsigned; SmartScreen asks «More info → Run anyway» once. The
  Node.js runtime (`node.exe`) carries the Node.js project's own signature.
- **Linux:** the `.deb` is not in an archive with a signed index; install it from the project's Releases page.

Updates never bring those warnings back: they are downloaded by the program itself, not by a browser, and checked by
the signature above.

## A release, step by step

GitHub never holds the Apple key, so the Mac app is signed between the build and the release:

1. Raise `version` in `package.json` (and the lock file), merged to `main`.
2. Run the `release` workflow by hand on `main` and download its artifact, `release`.
3. For each of the two Mac ZIPs, on the maintainers' signing machine: `packaging/mac/sign-mac-release.sh /abs/path/…zip`
   (signs, sends to Apple, waits for «Accepted», staples the answer onto the app).
4. On a Mac: `packaging/mac/check-signed.sh` on each app.
5. Make a **draft** release `vX.Y.Z` on that same commit, marked **pre-release**, with the two signed ZIPs attached, then
   publish it. The workflow builds everything else, refuses a Mac ZIP that is not signed, checked and of the same build,
   and signs the list. Until step 6 the release before it stays «Latest», for downloads and for updates.
6. When the run is green and every file is on the release, take the pre-release mark off and make it «Latest».

## Free signing for Windows — SignPath Foundation (not yet applied for)

SignPath Foundation signs open-source Windows programs at no cost, once the project is public, released, and known.
When the project applies, this is its code-signing policy, to publish on the project page:

> **Code signing policy.** Free code signing provided by [SignPath.io](https://signpath.io), certificate by
> [SignPath Foundation](https://signpath.org). Windows releases are built and signed only by the project's release
> workflow on GitHub-hosted runners, from a tagged commit of this repository; nothing built elsewhere is signed.
> Committers and reviewers: the repository's maintainers (listed on the repository); every release is made by a
> maintainer after the project owner's yes. **Privacy:** this program sends nothing to anyone except, once a day, one
> request to GitHub's public releases API asking for the newest release of this repository (no identifier, version or
> data is sent); the practice can switch automatic updates off. The ΕΡΓΑΝΗ filings it makes are the employer's own, to
> the Ministry of Labour, with the employer's own restricted login.

The workflow then gains a signing step for `KartaErgasias.exe` and the installer; nothing changes for those already
installed.
