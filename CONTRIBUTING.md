# Contributing

Thanks for helping. The most valuable contributions are **known-apps entries** and **wrong suggestions you found**.

## Reporting a wrong suggestion

Issues are public. Write your home folder as `~`, and leave out user names, company names and private project names,
also in the explanation text and screenshots.

Open an issue with:

- the folder name and where it is (`~/Library/Caches`, `~/.something`, …)
- what Leftover suggested and what it should be
- the explanation text Leftover showed

## Adding a known app

The table holds widely used apps and tools only. In the pull request, link a public source that shows the folder
name, such as the app's documentation or source code. "I have it on my computer" is not a reason to add an entry.

Edit [`Sources/LeftoverCore/Resources/known_apps.json`](Sources/LeftoverCore/Resources/known_apps.json):

```json
{
  "pattern": "^example(app)?$|com\\.example\\.app",
  "app": "Example",
  "what": "Example's downloaded media cache",
  "data": "",
  "rebuild": "Example downloads it again when needed."
}
```

| Field | Meaning |
|---|---|
| `pattern` | Case-insensitive regular expression matched against the folder or file name. The **first match wins**, so put specific patterns before general ones. Anchor with `^…$` when the name is short or common. |
| `app` | Name shown to the user. |
| `what` | What the folder holds, as a phrase that fits after "Example: …". |
| `data` | User data it may hold, such as "chat history and settings". Leave it empty if there is none. When set, a folder the rules call Safe becomes **Check first**, or **Keep** if the app is in use. |
| `rebuild` | What happens after removal. Leave it empty if it can't be rebuilt. |
| `keep` | Optional. `true` always keeps it, for example shell history. |
| `locations` | Optional. Only match in these places, by `Location` raw value, such as `["home_dot"]`. |

Then run `swift test`. The tests check that every pattern compiles, no pattern appears twice, and every entry has a name.
Add a case to `KnownAppsTests.lookups` for your entry.

## Changing rules

Rules are in [`Rules.swift`](Sources/LeftoverCore/Rules/Rules.swift) and are pure functions. Every change needs a
test in `RulesTests`. Prefer adding table knowledge over adding app names to rules.

Before and after a rule change, compare a real scan:

```bash
swift run leftover --quiet --csv /tmp/before.csv   # on main
swift run leftover --quiet --csv /tmp/after.csv    # on your branch
```

In the pull request, say how many verdicts changed and why. Don't attach the CSV files: they list your folders
and apps.

## Safety

Code that moves or deletes files lives only in [`Cleaner.swift`](Sources/LeftoverCore/Actions/Cleaner.swift).
Keep it that way. Tests must use `TempDir` and never touch real files or the real Trash.

## Code style

- Swift 6 toolchain in Swift 5 language mode, 4-space indent, lines up to 120 characters.
- Keep `LeftoverCore` free of SwiftUI.
- Write user-facing text in plain language: short sentences, no jargon.
