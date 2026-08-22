# GUI design notes

The app is built for people who may not know what Wine, DXGI, PDH, or a CrossOver bottle is.

The main screen therefore uses a simple order:

1. **Check your Mac**
2. **Fix Steam**
3. **Done**

## Design rules

- **One main button at a time.** The strongest button is the next thing the user should do: Install Steam, Fix Steam, or Make a Help Report.
- **Recognition instead of memory.** The app finds CrossOver and Steam bottles. The user does not type paths or remember commands.
- **Plain language first.** The main screen says “Fix Steam,” “Make a Help Report,” and “Restore Old Settings.” Names such as COM proxy, LUID, PDH, and registry paths stay in Advanced or the technical docs.
- **Small steps.** The app does not show ten setup choices at once. It checks the Mac, then asks for the Steam bottle, then runs the patch.
- **Progressive disclosure.** Logs, hashes, exact build numbers, and restore tools stay under Advanced.
- **Visible system status.** Every important check has text plus an icon. Color is never the only signal.
- **Safe failure.** If a newer CrossOver build does not pass the D3DMetal test, the patch stops and rolls back. The error screen gives one clear next action: Make a Help Report.
- **Short reading width.** The content column is capped so help text stays easy to scan on a large Mac display.
- **Native controls.** SwiftUI buttons, Picker, GroupBox, DisclosureGroup, ProgressView, SF Symbols, system typography, and semantic colors are used instead of custom fake controls.
- **Keyboard and VoiceOver.** The main action is the default keyboard action. Decorative icons are hidden from accessibility. Status icons have accessibility labels.
- **Reduce Motion.** The app follows the macOS Reduce Motion setting.
- **Light and dark mode.** The app uses system colors instead of a fixed palette.
- **No hidden destructive action.** Restore is clearly named and kept in Advanced.

## Why this approach

These choices follow established usability ideas used in Apple platform design and accessibility work: clear hierarchy, consistency, immediate feedback, recognition over recall, simple wording, error prevention, reversible actions, and progressive disclosure.

The project calls this **evidence-based interface design**. It does not claim that this specific app has been statistically proven by its own controlled user study.

## References

- Apple Human Interface Guidelines: https://developer.apple.com/design/human-interface-guidelines/
- Apple accessibility guidance: https://developer.apple.com/design/human-interface-guidelines/accessibility
- Apple typography guidance: https://developer.apple.com/design/human-interface-guidelines/typography
- WCAG 2.2 contrast guidance: https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html
- Nielsen Norman Group usability heuristics: https://www.nngroup.com/articles/ten-usability-heuristics/
