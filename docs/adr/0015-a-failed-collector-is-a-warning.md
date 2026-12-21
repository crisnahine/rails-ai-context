# A collector that fails inside a section is a warning, not an empty list

Status: accepted

An introspector answers one section from many collectors: the Turbo section alone reads frames, stream subscriptions, broadcasts and morph settings in separate methods. Most of those methods rescue every error and hand back an empty value through `RailsAiContext.debug_fail`, which printed only under `DEBUG`. The docs said an introspector raises on failure and `Introspector#call` records `{ error: msg }` with a warning. Collectors did neither: when frame parsing raised, `rails_get_turbo_map` left the Turbo Frames heading out, said nothing, and the agent read an app with no frames.

## Decision

- A collector keeps its rescue, so one failing part still costs only itself and the rest of the section is answered.
- `debug_fail` also records the failure while `Introspector` runs an introspector (`RailsAiContext.collecting_failures`): the label and the error, once per label.
- A value `RunCache` keeps for the run carries the failures recorded while it was read, and each later read records them again, so every section that reads it is partial, not only the first.
- `Introspector` adds those to `context[:_warnings]` beside the sections that failed, as `{ introspector:, collector:, error: }`. A section that raised gets its one `{ introspector:, error: }` entry and no collector entries. Past five collectors in one section, the rest are counted in one entry.
- Every surface that prints warnings tells the two apart: a section with `collector` is partial, one without it is gone. A tool that reads a section through `fetch_section` ends its answer with one `Partial answer:` line per failed collector of that section, an early answer such as "no match" included.
- A rescue whose caller reads the same facts another way passes `missing: false`, since nothing is missing. Loading a whole app folder with `eager_load_dir`, which the file-by-file walk after it always repeats, is the one such rescue now.

## Consequences

A gem bug or a file the gem cannot parse shows up in the answer, the context files, `rails ai:inspect` and `doctor`, and gets reported. A new collector rescue needs no extra code to be seen; a rescue that is not a lost part has to say `missing: false`. A composite tool ends its answer with the `Partial answer:` lines of every section the tools it composes read, once, and the composed answers inside it carry none. A section read without `fetch_section` prints no `Partial answer:` line; `rails_get_context` and `rails_onboard` list every other warning at the end.

## Alternatives not taken

- **Drop the collector rescues so a failure raises to `Introspector#call`**: matches the old docs, but one bug in one collector costs the whole section, and the partial answers the rescues were written for are lost.
- **Keep the rescues silent and print under `DEBUG` only**: nobody runs with `DEBUG`, so the answer stays a confident "none".
