# Releasing

The tag publishes, not the merge. `.github/workflows/release.yml` runs on a
pushed `v*` tag and does three things in order: the unit matrix, a gate that
demands an already-green E2E run for that exact commit, then the publish to
RubyGems, the GitHub release and the MCP registry.

Work this list top to bottom. Every item is checkable before the tag exists,
which matters because a tag that fails the version check has already been
pushed.

## Before the release commit

1. **The Changed section picks the number.** Read `## [Unreleased]` before
   renaming it. Anything under `Changed` that a consumer can observe - a
   renamed key in an MCP resource or a generated file, a flag that now refuses,
   an exit code that moved, a default that flipped - rules out a patch bump.
   Added entries rule one out too. A release whose whole section is `Fixed` is
   the patch case. Nothing downstream checks this, so it is decided here or not
   at all.
2. **The changelog section is the release notes.** Rename `## [Unreleased]` to
   `## [X.Y.Z] - YYYY-MM-DD`. The publish job extracts the notes with an awk
   range anchored on `^## \[X.Y.Z\]`, so a heading that does not match that
   shape exactly ships a release whose body is a link to the file.
3. **The version lives in two files and they must agree with the tag.**
   `lib/rails_ai_context/version.rb` is the one the workflow checks: the
   publish job compares the tag minus its `v` against `RailsAiContext::VERSION`
   and fails when they differ. `server.json` carries the same number for the
   MCP registry. The workflow rewrites `server.json` in its own checkout and
   commits the bump back to `main` on its own, so a stale value there costs an
   extra bot commit rather than a failed release. Bump both in the release
   commit anyway. `mcpb/manifest.json` keeps `0.0.0`: the publish job writes
   the tag's version into its own copy, checks it with the mcpb CLI, packs
   `mcpb/` and uploads the bundle the registry entry points at.
4. **Prose that names the last version goes stale where no check can see it.**
   `docs/COMPATIBILITY.md` names the release its proof sources come from. Grep
   the tree for the previous version before committing. The repository's About
   text on GitHub names the tool count, and no check reads it:
   `gh repo edit --description` changes it.
5. **The copy-paste prompts name one version floor.** `docs/PROMPTS.md` (and
   the README's copy of the recommended prompt) tells the AI tool to install
   `>= 5.35.1`, the first release with every flag and tool the prompts use:
   the install flags came in 5.35.0, the config sections in 5.35.1. It is one
   number for the whole page, because the daily-work prompts have no
   install step and run on what an install prompt put there. When a prompt
   starts using a flag or command a later release adds, raise every `5.35.1`
   there to that release, and tag it in the same session as the merge: until
   it is on RubyGems, a prompt pasted from the README on `main` cannot install
   it. `docs_prompts_spec` fails while the page and this item name different
   floors.
   Beyond that, `docs_prompts_spec` checks only the prompts' text: links,
   flags, tool names and that no prompt asks the user anything. For a changed
   install, flag or prompt, also paste each changed prompt into a fresh AI
   session on a copy of `spec/fixtures/static_app` and read what it did.

6. **The plugin ships from `main`, not from the tag.** Claude Code versions
   `plugins/rails-ai-context` by commit, so a change there reaches users on
   their next plugin update, before any release. Its scripts may only use what
   the release its requirement names already has
   (`plugins/rails-ai-context/scripts/gem_requirement.rb`); CI's plugin floor
   job runs them against that release from RubyGems, and fails while RubyGems
   does not have it. So the release commit leaves the requirement alone: a
   requirement no published gem meets stops every updated plugin's server. A
   release that changes what the plugin relies on, a tool or parameter
   `rules.md` names or what `doctor` and the update notice say about the
   plugin, raises it after the publish (item 12), and a plugin change that
   needs this release's gem waits for that commit. A commit that renames or
   drops a tool or parameter `rules.md` names keeps the old name served and in
   the rendered rules until that commit switches them: the main suite holds
   `rules.md` word for word to the checkout's rendering, and the floor job
   holds every name in it to the release the requirement names.

## Before the tag

7. **CI is green on the exact commit that will be tagged.** Check the run, do
   not infer it from a local pass. The release matrix is stricter than a local
   run in two ways: it runs seeds 1, 27377 and 90210 rather than a random one,
   and it runs `--order defined` as a fourth ordering no seed reproduces.
8. **A successful E2E run exists for that same SHA.** The E2E workflow does not
   run on tags, and the release's `e2e-gate` job asks the API for a completed
   successful `e2e.yml` run whose `head_sha` is this commit. Start it by hand
   from Actions and let it finish before tagging.

## Tagging

9. Tag the merge commit and push the tag. Nothing publishes until the tag is on
   the remote.

## After

10. **Confirm the release object exists and is not a draft**, and that its notes
    are this version's changelog section rather than the fallback sentence.
11. **Confirm the gem is on RubyGems and the version is in the MCP registry.**
    Both jobs skip themselves when the version is already published, so a skip
    in the log is not the same as a failure.
12. **Raise the plugin's requirement where item 6 says to.** Once item 11 shows
    the gem on RubyGems, set the requirement in
    `plugins/rails-ai-context/scripts/gem_requirement.rb` and the number
    `docs/SETUP.md` names (a spec holds the two together) to this version, in
    a commit on `main` that carries any plugin change that waited for it. The
    first release whose `doctor` and update notice know the plugin (it ships
    `lib/rails_ai_context/claude_code_settings.rb`) is one: CI's plugin floor
    job fails once such a release is out while the requirement still accepts
    one without that file.
13. **Close what the release closed.** On GitHub a comma list after one `Closes`
    keyword closes only the first issue. Write the keyword once per issue.
