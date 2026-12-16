#!/usr/bin/env bash
# Runs the workflow's own scripts against made-up alerts. `gh` is faked, so
# nothing here touches GitHub. Needs bash, jq and ruby.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"; export T
fails=0

step() { # file, job, step id -> script
  ruby -ryaml -e 'puts YAML.load_file(".github/workflows/#{ARGV[0]}.yml")["jobs"][ARGV[1]]["steps"].find { |s| s["id"] == ARGV[2] }["run"]' "$@"
}
step autopilot apps apps > "$T/apps.sh"
for s in check fetch report; do step watch-app "$s" "$s" > "$T/$s.sh"; done
step watch-app test after > "$T/after.sh"

cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" | tr '\n' ' ' >> "$T/calls"; echo >> "$T/calls"
case "$*" in *graphql*) [ ! -e "$T/api_down" ] || exit 1 ;; esac
case "$*" in
  *graphql*) cat "$T/alerts.json" ;;
  *pulls/*) cat "$T/pr.json" ;;
  *commits/*) echo basesha ;;
  *issues\?*) cat "$T/issues.json" ;;
  *dependabot/alerts*) [ ! -e "$T/alerts_off" ] ;;
  "api repos/o/r --jq .private") cat "$T/private" ;;
esac
GH
printf '#!/bin/sh\n' > "$T/bin/sleep"
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" GH_TOKEN=x REPO=o/r APP=o/r SEVERITY=critical RUN_URL=http://run

expect() { # name, wanted text, file
  if grep -qF -- "$2" "$3"; then echo "ok    $1"; else echo "FAIL  $1 (wanted: $2)"; cat "$3"; fails=$((fails + 1)); fi
}
alert() { # severity scope ecosystem patched update
  printf '{"number":7,"dependencyScope":%s,"securityVulnerability":{"severity":"%s","package":{"name":"lib","ecosystem":"%s"},"firstPatchedVersion":%s},"dependabotUpdate":%s}' "$2" "$1" "$3" "$4" "$5"
}
check() { # name, wanted, alert json...
  local name=$1 want=$2; shift 2
  local IFS=,
  echo "{\"data\":{\"repository\":{\"vulnerabilityAlerts\":{\"nodes\":[$*]}}}}" > "$T/alerts.json"
  : > "$T/out"
  GITHUB_OUTPUT="$T/out" bash "$T/check.sh" > /dev/null
  expect "$name" "$want" "$T/out"
}
pr() { # author mergeable
  echo "{\"user\":{\"login\":\"$1\"},\"mergeable\":$2,\"merge_commit_sha\":\"mergesha\",\"head\":{\"repo\":{\"full_name\":\"o/r\"}},\"base\":{\"ref\":\"main\",\"repo\":{\"full_name\":\"o/r\",\"default_branch\":\"main\"}}}" > "$T/pr.json"
}
P='{"identifier":"2"}'; OPEN='{"error":null,"pullRequest":{"number":5,"state":"OPEN"}}'
fix=$(alert CRITICAL '"RUNTIME"' NPM "$P" "$OPEN")
nofix=$(alert CRITICAL '"RUNTIME"' NPM null null)

pr 'dependabot[bot]' true
check "no alerts" "action=none"
check "high severity is ignored" "action=none" "$(alert HIGH '"RUNTIME"' NPM null null)"
check "development library is ignored" "action=none" "$(alert CRITICAL '"DEVELOPMENT"' NPM null null)"
check "fix PR is tested" "action=test" "$fix"
expect "tests GitHub's merge commit" "merge_sha=mergesha" "$T/out"
check "no fixed version" "action=offline" "$nofix"
check "unknown scope still counts" "action=offline" "$(alert CRITICAL null NPM null null)"
check "no-fix alert outranks a fixable one" "action=offline" "$fix" "$nofix"
check "Dependabot error" "action=offline" "$(alert CRITICAL '"RUNTIME"' NPM "$P" '{"error":{"title":"x"},"pullRequest":null}')"
check "waiting for a PR" "action=notify" "$(alert CRITICAL '"RUNTIME"' NPM "$P" null)"
check "closed PR" "action=notify" "$(alert CRITICAL '"RUNTIME"' NPM "$P" '{"error":null,"pullRequest":{"number":5,"state":"CLOSED"}}')"
check "GitHub Action" "action=notify" "$(alert CRITICAL '"RUNTIME"' ACTIONS null null)"
SEVERITY=high check "high severity counts when asked" "action=offline" "$(alert HIGH '"RUNTIME"' NPM null null)"
SEVERITY=high check "medium severity never counts" "action=none" "$(alert MODERATE '"RUNTIME"' NPM null null)"
touch "$T/alerts_off"; check "alerts turned off is not all clear" "action=notify"; rm "$T/alerts_off"
pr mallory true;            check "PR from someone else" "not a Dependabot PR" "$fix"
pr 'dependabot[bot]' false; check "conflicting PR" "cannot be merged cleanly" "$fix"
pr 'dependabot[bot]' null;  check "mergeability never known" "cannot be merged cleanly" "$fix"
touch "$T/api_down"; : > "$T/out"
if GITHUB_OUTPUT="$T/out" bash "$T/check.sh" > /dev/null 2>&1; then echo "FAIL  API outage should stop the run"; fails=$((fails + 1)); else echo "ok    API outage stops the run"; fi
rm "$T/api_down"
if grep -qE "action=(none|offline|test)" "$T/out"; then echo "FAIL  API outage gave advice"; fails=$((fails + 1)); else echo "ok    API outage gives no advice"; fi

report() { # name, wanted, action, before, after
  : > "$T/calls"
  GITHUB_STEP_SUMMARY=/dev/null ACTION=$3 REASON="lib has no fixed version" ALERTS=lib PR=5 BEFORE=$4 AFTER=$5 bash "$T/report.sh" > "$T/said"
  expect "$1" "$2" "$T/said"
}
echo '[]' > "$T/issues.json"
report "good fix" "Recommend merging o/r#5" test success success
expect "opens an issue" "issues -f title=Security Autopilot: o/r" "$T/calls"
report "fix breaks tests" "offline: the tests fail with the fix" test success failure
report "no fix available" "offline: lib has no fixed version" offline "" ""
report "tests already broken" "already fail without the fix" test failure skipped
report "test job died" "did not finish" test "" ""
report "check job died" "alert check itself failed" "" "" ""
report "all clear" "no alerts to act on" none "" ""
report "good fix" "Recommend merging" test success success
jq -n --rawfile b "$T/said" '[{number:9,title:"Security Autopilot: o/r",body:($b|rtrimstr("\n"))}]' > "$T/issues.json"
report "same result again" "Recommend merging" test success success
if grep -q comments "$T/calls"; then echo "FAIL  repeat result sent a notification"; fails=$((fails + 1)); else echo "ok    repeat result stays quiet"; fi
report "result changed" "offline" offline "" ""
expect "changed result notifies" "issues/9/comments" "$T/calls"
report "cleared" "no alerts to act on" none "" ""
expect "closes the issue" "state=closed" "$T/calls"

apps() { # name, wanted, private, APPS
  echo "$3" > "$T/private"; : > "$T/out"
  GITHUB_OUTPUT="$T/out" APPS=$4 bash "$T/apps.sh" > "$T/said" 2>&1 || true
  cat "$T/out" >> "$T/said"; expect "$1" "$2" "$T/said"
}
apps "reads the app list" 'apps=[{"repo":"a/b","test":"x","severity":"critical"},{"repo":"c/d","test":"y","severity":"high"}]' true '[{"repo":"a/b","test":"x"},{"repo":"c/d","test":"y","severity":"high"}]'
apps "refuses a public repo" "This repo is public" false '[{"repo":"a/b","test":"x"}]'
apps "missing list" "APPS variable is not set" true ""
for bad in '[]' 'nope' '{}' '["a/b"]' '[{"repo":"a/b"}]' '[{"repo":"b","test":"x"}]' '[{"repo":"a/b","test":"x","severity":"low"}]'; do
  apps "rejects $bad" "must be a JSON list" true "$bad"
done

# Fetch from a local repo, and prove the token is not left in the download.
git init -q "$T/src"
commit() { git -C "$T/src" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$1"; git -C "$T/src" rev-parse HEAD; }
b=$(commit one); m=$(commit two); git -C "$T/src" config uploadpack.allowAnySHA1InWant true
(mkdir "$T/f" && cd "$T/f" && WATCH_TOKEN=sekret URL="file://$T/src" BASE_SHA=$b MERGE_SHA=$m bash "$T/fetch.sh" > /dev/null
 git -C before rev-parse HEAD; git -C after rev-parse HEAD) > "$T/got" 2>&1 || true
expect "fetches the code before the fix" "$b" "$T/got"; expect "fetches the code after the fix" "$m" "$T/got"
secret=$(printf 'x-access-token:sekret' | base64)
if [ -e "$T/f/code.tgz" ] && ! grep -rqE "sekret|$secret" "$T/f/before" "$T/f/after"; then echo "ok    token is not in the download"; else echo "FAIL  token left in the download"; fails=$((fails + 1)); fi

if TEST_COMMAND='[ -e "$T/second" ] || { touch "$T/second"; exit 1; }' bash -e "$T/after.sh"; then echo "ok    flaky test is retried once"; else echo "FAIL  retry"; fails=$((fails + 1)); fi
if TEST_COMMAND=false bash -e "$T/after.sh"; then echo "FAIL  broken test passed"; fails=$((fails + 1)); else echo "ok    broken test still fails"; fi

echo; [ "$fails" = 0 ] && echo "All passed" || { echo "$fails failed"; exit 1; }
