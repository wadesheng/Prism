# Prism macOS 26 UI/UX refresh

## Product posture

Prism is a quiet, trustworthy personal wealth decision workspace. The interface prioritizes confirmed change, review needs, the next decision, and the evidence behind each conclusion; it is not a metric dashboard, trading terminal, or daily budgeting app.

## Navigation

The sidebar exposes five stable workspaces:

1. 决策简报
2. 财富
3. 分析
4. 计划
5. 记录

Financial reminders and Data Completeness are cross-workspace review states with a compact sidebar entry. Settings remains a separate macOS scene.

## Visual system

- Platform baseline: macOS 26 and native SwiftUI.
- Navigation layer: system sidebar, toolbar, sheets, command palette, and Liquid Glass.
- Content layer: open system-adaptive canvas, tables, lists, editorial text, hairline dividers, and restrained flat surfaces.
- Brand accent: low-saturation teal (`PrismTheme.accent`).
- Semantic colors: red, orange, and green only for financial status and risk meaning.
- Density: comfortable desktop density by default; important data remains legible at the minimum supported window size.
- Motion: state and hierarchy only; system Reduce Motion behavior is respected.

## Interaction model

- Summary first, with deeper evidence disclosed in lists, detail panes, and inspectors.
- Collections use native tables or source lists instead of card grids.
- Toolbar and menu commands remain discoverable; `⌘K` opens the command palette.
- `⌘1` through `⌘5` switch the five primary workspaces.
- `⌘F` and toolbar search remain scoped to the visible workspace.
- Sheets are reserved for focused creation, import, restore, and confirmation flows.
- Financial calculations, privacy boundaries, immutable history, and explicit Provider authorization remain unchanged.

## Concept references

- [Decision Brief](decision-brief-concept.png)
- [Wealth](wealth-concept.png)
- [Analysis](analysis-concept.png)
- [Records and command palette](records-command-concept.png)

The concepts define hierarchy, container model, palette, typography character, and interaction density. Generated copy and sample values are illustrative; implementation copy must use Prism’s canonical domain language and real local presentation data.
