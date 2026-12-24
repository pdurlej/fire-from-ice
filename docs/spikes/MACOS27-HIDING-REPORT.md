# macOS 27 hiding: spike report

Tested on 2026-12-24 on one Mac: macOS 27.2.1 (26B131), built-in display with a
notch, 35 menu bar items. Brief: [`MACOS27-HIDING-SPIKE.md`](MACOS27-HIDING-SPIKE.md).

## 1. Result

**Yes, hiding works on macOS 27.2.1.** Fire hides and shows its Hidden section
through the assessment-mode allowlist, without entitlements and without a
Developer ID signature. Two conditions apply: Fire must run from
`/Applications`, and hiding works per app, not per icon.

Which apps are hidden is chosen in Settings, under Menu Bar Layout. The brief
left that pane out of the spike. It was added afterwards, because on a full menu
bar there was no other practical way to choose.

## 2. Probe

`scripts/probes/menu_bar_allowlist_probe.m` runs without Fire.

```text
MBAssessmentModeConfiguration: found
MBAssessmentModeAssertion: found
hiding com.if.Amphetamine, allowing 153 apps
activation: ok
Press Enter to bring the icon back.
restored
```

| Row | Agent's observation (the owner's result goes in the PR) |
|---|---|
| Q1 hide one app, Enter restores | Only that icon disappeared, and it came back |
| Q2 `kill -9` while hidden | Icons were back at the first check, after 1.5 s |

An earlier run on 2026-11-30 concluded that nothing gets hidden. That was wrong:
its screenshots were taken before the activation had finished.

## 3. Facts from the brief

| Fact | Status |
|---|---|
| Both classes and their methods exist | Verified |
| The list is an allowlist, and the bar reflows | Verified |
| The restriction ends with the process | Verified: `invalidate`, normal exit, `kill -9` |
| Granularity is per app | Consistent with every run; an app with two icons was not tested |
| System items `0...8` keep Apple's items | **Partly wrong.** Spotlight is `com.apple.campo` and disappears unless listed, so Fire never hides `com.apple.*` |
| An empty system item list hides Apple's items | Not tested |
| `NSSet` throws | Not tested; Fire passes arrays |
| Activation is asynchronous | Verified for success. No activation failed, so the failure path is only covered by unit tests of the retry rule |
| `dlopen` needs no entitlement | Verified, with an ad-hoc signature |
| Items can be found through `AXExtrasMenuBar` | Verified, with gaps (see below) |

New facts, not in the brief:

- **The allowlist only matches apps inside `/Applications`.** MenuBarAgent
  stores an app from anywhere else as `adhocBinary` with a file path, and no
  bundle id matches that. The same ad-hoc signed probe kept its own icon from
  `/Applications` and lost it from `~/Applications` and a build folder. A
  Developer ID signature made no difference.
- **Items that don't fit aren't in Accessibility.** Hiding frees space, more
  items appear, and those may need hiding too. Fire repeats until nothing new
  shows up. The first run took about 20 seconds for 20 apps; later launches use
  the remembered sections and hide everything at once.
- **Icon order can change near a divider.** macOS keeps saving positions while
  some items are hidden. After the first test runs, a few neighbouring icons had
  swapped places. Later show and hide cycles kept the order. A ⌘-drag of one
  visible icon, and back, also changed the saved order of a few hidden ones.

## 4. Ported files

None. No Thaw code was used, from any tag. Everything is written against Apple's
framework.

| File | Role |
|---|---|
| `Ice/MenuBar/Hiding/FireAssessmentModeAssertion.h/.m` | Private calls, wrapped in `@try/@catch` |
| `Ice/MenuBar/Hiding/MenuBarItemObserver.swift` | Finds items through Accessibility |
| `Ice/MenuBar/Hiding/MenuBarAllowlistPolicy.swift` | Pure decisions, tested in `FireLogic` |
| `Ice/MenuBar/Hiding/AssessmentModeHidingController.swift` | Connects them to Fire's sections |
| `Ice/Settings/SettingsPanes/MenuBarAppSectionsSettingsPane.swift` | The Layout pane on macOS 27: a list of apps with a section for each |

There is no `MenuBarHidingBackend` protocol. The old behaviour is the width of
the divider itself, so a check at four call sites was smaller than a protocol
with one real implementation.

How the safety requirements are met:

- **Never empty the bar:** no allowlist is built without known apps, a failed
  enumeration changes nothing, and Fire doesn't hide at all when it runs outside
  `/Applications`, where its own icon would go too.
- **No hot loop:** a failed configuration waits 5 seconds.
- **No flapping:** an unchanged allowlist isn't activated again, the list of
  known apps only grows, and a known app changes section only when the user picks
  one in Settings or drags an icon or a divider across the other.
- **Fail open:** if the framework, a class or a method is missing, Fire logs it
  and behaves as before.

## 5. Known limits

- **Dragging on a full bar.** When items overflow, Fire's divider ends up behind
  the system's `«` button, so icons can't be dragged across it. Use the list in
  Settings instead.
- The list can't tell whether an app without a visible icon has one. Such apps
  are under "Other running apps".
- Apps outside `/Applications` disappear whenever any section is hidden.
- Apple's own items can't be hidden.
- Some apps don't report their item to Accessibility. They always stay visible.
- Not tested: ⌘-drag of an icon or a divider between sections, showing the
  Always-Hidden section, several displays, lock and unlock, sleep, relaunching a
  hidden app, long-term use, and running next to another menu bar manager such
  as Bartender.

## 6. SDK

All runs used Xcode 27.3 (macOS 27.3 SDK). CI builds with Xcode 26; that build
has not been run on macOS 27.

With Xcode 27.3 the dependency CompactSlider 1.2.1 doesn't compile
(`ProminentCompactSliderStyle.swift:37`, ambiguous use of `opacity`). The local
builds used a one-line patch in DerivedData that is not part of the PR. A real
fix belongs to issue #40.

## 7. Follow-ups

| Task | Size |
|---|---|
| Update CompactSlider, or replace it, for Xcode 27 | Smaller model |
| Tell the user when Fire doesn't hide because it isn't in `/Applications` | Smaller model |
| Ice Bar and search on 27 | Strong model |
| Order through `TrailingItemPreferredPositions` | Strong model |
| Show on hover on 27: untested, and each check can cost up to 40 ms on the main thread | Strong model |
| README: replace "hiding does not work yet" with the release that ships this | Smaller model |
