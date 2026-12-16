# Security Autopilot

Watches your apps for serious security alerts in the libraries they use, tests
the fix, and tells you what to do. It runs from its own GitHub repo. Nothing is
installed in the apps it watches.

**This version is watch-only.** It opens a GitHub issue with its recommendation.
It has no code to merge, deploy or take an app offline.

## What it does

Every three hours it reads each app's open Dependabot alerts. It ignores
libraries used only for development.

| Situation | Recommendation |
|---|---|
| Fix PR exists and the tests pass with it | Merge it |
| Fix PR exists and the tests fail with it | Take the app offline |
| No fixed version, or Dependabot can't update it | Take the app offline |
| Tests already fail without the fix | Needs a look |
| Fix PR is missing, closed or conflicting | Needs a look |
| Alerts can't be read | Needs a look |

Each app gets one issue in the watcher's repo. You are notified only when the
recommendation changes.

## Set it up

1. **Make a private copy of this repo:** choose **Use this template > Create a
   new repository**, then **Private**. Reports say which of your apps are
   vulnerable, so the watcher refuses to run from a public repo.
2. **In each app's repo**, turn on Dependabot alerts and Dependabot security
   updates under **Settings > Advanced Security**.
3. **Create a [fine-grained token](https://github.com/settings/personal-access-tokens/new)**
   limited to the apps you want to watch, with read-only access to **Contents**,
   **Dependabot alerts** and **Pull requests**. Save it in your private copy as
   the Actions secret `WATCH_TOKEN`.
4. **List your apps** in your private copy's Actions variable `APPS`:

```json
[
  { "repo": "you/web-app", "test": "npm ci && npm test" },
  { "repo": "you/api", "test": "pip install -r requirements.txt && pytest", "severity": "high" }
]
```

| Setting | Meaning |
|---|---|
| `repo` | The app's GitHub repo |
| `test` | Installs the app and runs its tests. Any language works |
| `severity` | `critical` (default), or `high` to include both |

5. Start it from the **Actions** tab, or wait for the schedule.

To stop it, disable the workflow in the Actions tab. To accept a risk, dismiss
the alert in Dependabot. When the token expires, you get a "Needs a look" issue.

## How it stays safe

- The token only needs read access to your apps.
- Fixes are tested in a separate job that never holds the token.

## Limits

- GitHub repos only, and only libraries Dependabot supports.
- It trusts your tests. It can't tell whether they are thorough.
- If a repo has several apps or folders, `test` must cover all of them.
  Otherwise a fix in an untested folder will look safe.
- It doesn't check whether your app uses the vulnerable part of a library, so it
  may recommend going offline unnecessarily.
- It tests one fix PR per app per run.
- Tests run on `ubuntu-latest` without secrets, so tests that need real
  credentials will fail.
- Runs use your GitHub Actions minutes, and more apps use more minutes.

## Not built yet

Merging the fix, checking the live app afterwards, and taking it offline.

## Test it

Uses made-up alerts and never contacts GitHub. Needs bash, git, jq and ruby.

```bash
./test/run.sh
```

## Licence

MIT
