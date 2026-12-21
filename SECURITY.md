# Security Policy

## Supported Versions

Only the latest 5.x release gets security fixes.

## Reporting a Vulnerability

If you discover a security vulnerability in rails-ai-context, please report it responsibly:

1. **Do NOT open a public GitHub issue.**
2. Email **crisjosephnahine@gmail.com** with:
   - Description of the vulnerability
   - Steps to reproduce
   - Potential impact
3. You will receive a response within 48 hours.
4. A fix will be released as a patch version as soon as possible.

## Security Design

[docs/SECURITY.md](docs/SECURITY.md) is the full security model: read-only tools, the `rails_query` safety layers, sensitive file blocking and its default patterns, path checks, redaction and the HTTP endpoint guard.

The gem makes outbound HTTPS requests in two places. `rails_search_docs` fetches Rails documentation from GitHub raw content when called with `fetch: true`. The standalone binary (installed with `gem install`, not through the app's Gemfile) asks `https://rubygems.org/api/v1/versions/rails-ai-context/latest.json` for the latest version at most once a day, in a child process that sends nothing about the app, and writes the answer to `rails-ai-context/latest` under `$XDG_STATE_HOME` (`~/.local/state`). `RAILS_AI_CONTEXT_NO_UPDATE_CHECK=1` turns it off; it is off in CI and in a copy the app's bundle runs. All other tools are offline.
