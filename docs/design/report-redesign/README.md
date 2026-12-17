# Report design reference

The [replacement plan](../../plans/2026-12-16-report-redesign.md) preserves the existing offline generator during the regression phase. These are visual targets for the candidate renderer. The automated [parity tests](../../../tests/JavaScript/report-parity.test.mjs) exercise the current shipping renderer separately.

## Blue dark mode

![Desktop action list in blue dark mode](ref-actions-blue.png)

Use the same navy surfaces and blue interaction colors for **Dark** and for **System** when the device prefers dark mode. Light and print retain their original colors. Keep the green success state distinct from interactive links. Use labels and icons as well as color for status.

| Role | Dark | Light |
|---|---|---|
| Page | `#0C1627` | `#F7F9F9` |
| Panels, navigation and drawer | `#152339` | `#FFFFFF` |
| Subtle and highlighted backgrounds | `#1C304C`, `#1E3C62` | `#F2F7F6`, `#E5F4EE` |
| Primary, secondary and muted text | `#EDF4FF`, `#C4D3E9`, `#A5B9D5` | `#142D33`, `#3F565F`, `#536970` |
| Separators and borders | `#2D4160`, `#445E80` | `#DFE7E7`, `#CFDADB` |
| Interactive accent and text on accent | `#89BCFF`, `#081C36` | `#006A57`, `#FFFFFF` |
| Success text | `#7DE0C0` | `#006A57` |

## Review views

| Surface | What to check |
|---|---|
| Briefing at 1280 × 850 in [dark](ref-brief-blue.png) and [light](ref-brief-light.png) | One lead action, a visible scope caveat, distinct score and work populations, no universal assumption about the lead issue. |
| Evidence at [650px](ref-grants-blue.png) and [390px](ref-narrow-blue.png) | Both app names, exact permission tokens, shared versus unique grants, source attribution, no empty raw block. Rows stack at phone width. |
| [Executive print layout](ref-print.png) | Light paper, legible warnings, no raw records. Verify pagination separately on A4 and Letter. |

These Chromium screenshots use only synthetic examples from the [ten-observation fixture](../../../tests/Fixtures/Report/legacy-report.json). The visual scenario precedes assessor decisions, omits the optional hunt, substitutes a user inventory for that collector and uses fixture-specific coverage copy. The phone image uses an extended viewport to show the whole drawer. The sample counts, logo, explanatory text and work order are illustrative. The shipping logic must use the actual assessment scope, eligible findings, branding options and collector metadata.
