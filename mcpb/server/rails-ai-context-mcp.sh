#!/bin/sh
# Starts the rails-ai-context MCP server (stdio) for the app folder given as $1.
set -e

app=$1
if [ -z "$app" ]; then
  echo "rails-ai-context: no Rails app folder set. Pick one in the bundle's settings." >&2
  exit 1
fi

# The Ruby the nearest folder up from the current one names, read by the gem's own reader (mise's files, then
# .tool-versions, then .ruby-version): nothing where none names one, "?" where one names it in a shape not read.
PIN_READER='require "rails_ai_context/workspace_server"
named = Pathname(Dir.pwd).ascend.lazy.filter_map { |dir| RailsAiContext::WorkspaceServer.ruby_named_in(dir) }.first&.last
print named&.empty? ? "?" : named.to_s'

# Whether the gem's executable on PATH runs on the Ruby the app names. Its first line names that Ruby, or names
# env or a version manager's shim, which runs the ruby on PATH; that one is asked from the app's folder, where a
# shim picks by folder as the server will. A pin that Ruby can't read, or a file it can't open, says no.
runs_app_ruby() {
  exe=$(command -v rails-ai-context 2>/dev/null) || return 1
  ruby=$(LC_ALL=C sed -n '1{s/^#![[:space:]]*\([^[:space:]]*\).*/\1/p;q;}' "$exe" 2>/dev/null) || ruby=
  case ${ruby##*/} in
    ruby | ruby[0-9]* | ruby-[0-9]*) ;;
    *) ruby=ruby ;;
  esac
  pinned=$(cd "$app" 2>/dev/null && "$ruby" -e "$PIN_READER" </dev/null 2>/dev/null) || return 1
  [ -z "$pinned" ] && return 0
  running=$(cd "$app" 2>/dev/null && "$ruby" --disable-gems -e 'print RUBY_VERSION' </dev/null 2>/dev/null) || return 1

  pinned=${pinned#ruby-}
  pinned=${pinned%%@*}
  case $running in
    "$pinned" | "$pinned".*) return 0 ;;
  esac
  return 1
}

# A desktop client starts servers with its own short environment, which misses
# the gem under a Ruby version manager: rbenv, asdf and mise need the login
# shell's PATH, rvm and chruby its GEM_HOME and GEM_PATH too. That environment can
# also hold a default Ruby other than the one the app names, which rvm and chruby
# switch only inside a shell. The shell starts in the app's folder, as a version
# manager that switches by folder (rvm) reads the app's .ruby-version when the
# shell loads. The marker skips whatever the shell's profile prints. Where the
# login shell's PATH has no gem, the client's environment stays.
if [ -n "$SHELL" ] && ! runs_app_ruby; then
  login_env=$(cd "$app" 2>/dev/null || :; "$SHELL" -ilc 'printf "%s\n" __rails_ai_context_env__; env' </dev/null 2>/dev/null |
    sed -n '/^__rails_ai_context_env__$/,$p') || true
  login_path=$(printf '%s\n' "$login_env" | sed -n 's/^PATH=//p' | head -n 1)
  if [ -n "$login_path" ] && (PATH=$login_path; command -v rails-ai-context >/dev/null 2>&1); then
    for name in PATH GEM_HOME GEM_PATH; do
      value=$(printf '%s\n' "$login_env" | sed -n "s/^$name=//p" | head -n 1)
      if [ -n "$value" ]; then
        export "$name=$value"
      else
        unset "$name"
      fi
    done
  fi
fi

if ! command -v rails-ai-context >/dev/null 2>&1; then
  echo "rails-ai-context: the gem's executable is not on PATH ($PATH). Run: gem install rails-ai-context" >&2
  exit 1
fi

# The login shell's PATH and gem paths already name the app's Ruby; from the
# app's folder, rbenv's and asdf's shims pick the same one.
cd "$app"
exec rails-ai-context serve
