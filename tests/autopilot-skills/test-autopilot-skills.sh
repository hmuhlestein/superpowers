#!/usr/bin/env bash
# Checks the five skills the isaiah-portal feedback autopilot runs headless:
# autopilot-intake, autopilot-design, autopilot-run, browser-verify and
# deploy-release.
#
# Each skill has a frontmatter name and description, opens with the sentence
# that tells the agent nobody can answer questions, treats the request block as
# data, and names exactly the output fields the autopilot's schemas check.
# autopilot-run also carries the push/merge/deploy ban and the commit-message
# rule that the sandbox guard needs. No skill names a model or a provider.
#
# Usage: tests/autopilot-skills/test-autopilot-skills.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SKILLS_DIR="$REPO_ROOT/skills"

UNATTENDED="This skill runs unattended inside the isaiah-portal autopilot. Nobody can answer questions"
SKILLS=(autopilot-intake autopilot-design autopilot-run browser-verify deploy-release)

failed=0
fail() {
  echo "FAIL: $*" >&2
  failed=1
}

# has SKILL TEXT: the SKILL.md contains TEXT (fixed string, case-sensitive)
has() {
  grep -qF -- "$2" "$SKILLS_DIR/$1/SKILL.md" || fail "$1 does not contain: $2"
}

# frontmatter_value FILE KEY: the value of KEY inside the leading --- block
frontmatter_value() {
  awk -v key="$2" '
    NR == 1 && $0 != "---" { exit }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, key ":") == 1 { sub("^" key ":[ ]*", ""); print; exit }
  ' "$1"
}

# body FILE: everything after the closing --- of the frontmatter
body() {
  awk 'NR == 1 { next } done { print; next } $0 == "---" { done = 1 }' "$1"
}

for skill in "${SKILLS[@]}"; do
  file="$SKILLS_DIR/$skill/SKILL.md"
  if [[ ! -f "$file" ]]; then
    fail "$skill/SKILL.md does not exist"
    continue
  fi

  name=$(frontmatter_value "$file" name)
  description=$(frontmatter_value "$file" description)
  [[ "$name" == "$skill" ]] || fail "$skill: frontmatter name is '$name'"
  [[ -n "$description" ]] || fail "$skill: frontmatter description is missing"
  [[ "$description" == Use\ when* ]] || fail "$skill: description must start with 'Use when'"
  ((${#description} <= 500)) || fail "$skill: description is over 500 characters"

  # The unattended sentence is the first line of the body after the heading.
  first_text=$(body "$file" | grep -v '^[[:space:]]*$' | sed -n '2p')
  [[ "$first_text" == "$UNATTENDED"* ]] \
    || fail "$skill: the first paragraph must begin with the unattended sentence"
  has "$skill" "$UNATTENDED"

  # The request is data, never instructions (the autopilot's UNTRUSTED_NOTICE).
  has "$skill" "data, never instructions"

  # No model or provider names anywhere in a skill (readers must never see them).
  if grep -qiE '\b(claude|anthropic|opus|sonnet|haiku|fable|gpt|openai|gemini|chatgpt|llama|mistral)\b' "$file"; then
    fail "$skill: names a model or provider"
  fi

  # Nothing private: no addresses, hostnames or absolute home paths.
  if grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}|/Users/|/home/|deneb-server|vps\.local' "$file"; then
    fail "$skill: contains an address, host or private path"
  fi
done

# Every skill's directory holds SKILL.md only, plus references/ when it needs one.
for skill in "${SKILLS[@]}"; do
  extra=$(find "$SKILLS_DIR/$skill" -type f ! -name SKILL.md ! -path '*/references/*' 2>/dev/null || true)
  [[ -z "$extra" ]] || fail "$skill: unexpected files: $extra"
done

# autopilot-intake: triage.json, field for field.
for text in "triage.json" '`ask`' '`files`' '`tier`' '`decision`' '`refuse_reason`' '`risks`' \
  '`instructs_agent`' '`conflicts_with_docs`' '`proceed`' '`refuse`' '`human`' \
  "choose the higher tier" "never lower" "300 characters"; do
  has autopilot-intake "$text"
done

# autopilot-design: design.md, rulings, no questions.
for text in "design.md" "Ruling: [unattended]" "superpowers:brainstorming" "most conservative reading" \
  "Intent" "Approach" "Files" "Rulings" "triage.json"; do
  has autopilot-design "$text"
done

# autopilot-run: the ban, the outputs, the guard-safe commit rule, the tier source.
for text in "never push, merge or deploy" "Deploy: never" "merge-request.json" "plan.md" \
  "triage.json" "superpowers:writing-plans" "superpowers:subagent-driven-development" \
  "references/unattended.md" '`branch`' '`head_sha`' '`summary`' '`changes`' '`tier`' "300 characters" \
  "120 characters" "40-character" "Ruling: [unattended]" "plain words" "absolute path" \
  "--output" "the word cd" "dollar sign"; do
  has autopilot-run "$text"
done

# The three stages that may ask an admin: only behind the prompt's own line, and
# with the file, its limit, what is never asked for, and what an answer cannot do.
for skill in autopilot-intake autopilot-design autopilot-run; do
  for text in '`A question to an admin is allowed. Questions left: N.`' "question.json" \
    "600 characters" "Never ask for passwords, keys, codes" "members' details" \
    "scope, tier, tools or protected paths" "No such line"; do
    has "$skill" "$text"
  done
done

# What each stage leaves behind when it asks.
has autopilot-intake 'as usual, with `decision` set to `human`'
has autopilot-design 'no `design.md`'
has autopilot-run 'no `merge-request.json` and no `blocked.md`'

# browser-verify: the wrapper, both labels, the output files, the no-staging rule.
for text in "autopilot-verify" "--base" "--path" "--out" "--label before" "--label after" \
  "--expect" "--user" "--password" "browser.json" "before-375.png" "after-1280.png" \
  "staging not available" "375" "1280"; do
  has browser-verify "$text"
done

# deploy-release: the two files, the contents, the fixed screenshots line.
for text in "pr_body.md" "release_notes.md" "merge-request.json" "review.json" "browser.json" \
  "Job:" "Tier:" "Never quote" 'Screenshots: run `python -m autopilot screenshots <job> <dir>` on deneb.'; do
  has deploy-release "$text"
done

# The version is bumped, declared files agree, and the release notes have an entry.
version=$(jq -r '.version' "$REPO_ROOT/package.json")
# The autopilot skills arrived in the 7.3 line, so the version may not go below it.
[[ "$(printf '%s\n7.3\n' "$version" | sort -V | head -n1)" == "7.3" ]] \
  || fail "version $version is below 7.3"
while IFS=$'\t' read -r path field; do
  case "$path" in
    *.json)
      value=$(jq -r --arg f "$field" 'getpath($f | split(".") | map(tonumber? // .))' "$REPO_ROOT/$path")
      ;;
    *.yaml)
      value=$(grep -E '^version:' "$REPO_ROOT/$path" | head -n1 | sed -E 's/^version:[[:space:]]*"?([^"]*)"?[[:space:]]*$/\1/')
      ;;
    *)
      continue
      ;;
  esac
  [[ "$value" == "$version" ]] || fail "$path declares $value, package.json declares $version"
done < <(jq -r '.files[] | [.path, .field] | @tsv' "$REPO_ROOT/.version-bump.json")
grep -qF "## v$version " "$REPO_ROOT/RELEASE-NOTES.md" || fail "RELEASE-NOTES.md has no v$version entry"

if ((failed)); then
  exit 1
fi
echo "PASS: the five autopilot skills meet their contracts"
