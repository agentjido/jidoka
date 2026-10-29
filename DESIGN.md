---
name: Jidoka Workbench
description: A compact agent harness with a flexible application canvas.
colors:
  plum: "#b04fa6"
  plum-strong: "#c45bb8"
  charcoal: "#18191b"
  charcoal-panel: "#17181a"
  charcoal-raised: "#202126"
  porcelain: "#f7f5f2"
  porcelain-panel: "#fbfaf8"
  ink-dark: "#211f22"
  ink-light: "#f4f4f5"
  muted-dark: "#9698a2"
  muted-light: "#777178"
  line-dark: "#303137"
  line-light: "#d9d4d7"
  unavailable: "#657184"
  blue-accent: "#397fba"
  amber-accent: "#a96e19"
  overlay-soft: "rgb(0 0 0 / 28%)"
  overlay: "rgb(0 0 0 / 30%)"
  backdrop: "rgb(0 0 0 / 54%)"
typography:
  title-lg:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "25px"
    fontWeight: 650
    lineHeight: 1.2
  title:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "24px"
    fontWeight: 650
    lineHeight: 1.2
  title-md:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "21px"
    fontWeight: 650
    lineHeight: 1.2
  title-sm:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "18px"
    fontWeight: 620
    lineHeight: 1.25
  body-lg:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.5
  body:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.5
  label:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.2
  label-sm:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "11px"
    fontWeight: 650
    lineHeight: 1.2
    letterSpacing: "0.08em"
  label-xs:
    fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"
    fontSize: "10px"
    fontWeight: 650
    lineHeight: 1.2
    letterSpacing: "0.08em"
rounded:
  code: "3px"
  control: "4px"
  row: "5px"
  surface: "7px"
  input: "8px"
  message: "11px"
  bubble: "14px"
  circle: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "18px"
  xl: "24px"
components:
  button-primary:
    backgroundColor: "{colors.plum}"
    textColor: "{colors.ink-light}"
    rounded: "{rounded.control}"
    padding: "10px 14px"
  input-dark:
    backgroundColor: "{colors.charcoal-raised}"
    textColor: "{colors.ink-light}"
    rounded: "{rounded.control}"
    height: "42px"
---

# Design System: Jidoka Workbench

## Overview

Jidoka is a compact operating surface for agents, conversations, and agent-built applications. It uses a flat desktop-harness form. The interface must feel like a precise tool, not a dashboard or a collection of cards.

The visual identity comes from the Jidoka plum mark, dense information layout, thin rules, and restrained controls. The agent output and the application canvas are the focus. Decorative chrome stays quiet.

## Colors

Dark mode uses flat charcoal fields. Light mode uses warm porcelain fields. Both modes keep the same structure and contrast hierarchy.

- Plum is the default accent for selection, focus, and the primary action.
- Blue and amber are optional accent variants. They do not change status meaning.
- Green, blue, amber, and neutral status colors always include text labels. Color is not the only signal.
- The accent must stay rare. Do not apply it to large surfaces.

## Typography

Use the local system sans-serif stack. Text must stay compact and clear at desktop application density.

- Page and canvas titles use 18–24 px and 620–650 weight.
- Body text uses 14 px with a 1.45–1.55 line height.
- Navigation and table labels use 10–12 px. Uppercase labels use moderate tracking.
- Use monospace only for code, event data, and tool arguments.

## Layout

The desktop shell has three independent zones:

- A fixed 184 px agent rail.
- A 494 px conversation surface when the app canvas is open.
- A flexible application canvas that receives all remaining width.

At widths below 1180 px, the rail and conversation become smaller. At 900 px and below, conversation and canvas stack. At 640 px and below, the agent rail reduces to an icon-width strip. The application canvas remains a real interactive surface; do not replace it with summary cards.

Use 1 px rules to define regions. Use compact spacing in 4, 8, 12, 18, and 24 px steps.

## Elevation & Depth

The workbench is flat by default. Use tonal changes and borders instead of shadows. A shadow is allowed only for temporary overlays such as the settings drawer.

## Shapes

Use 4 px corners for controls and 7 px corners for small surfaces. Use circles for avatars and icon buttons. Avoid large rounded cards and pill-shaped containers. Status chips can use small rounded corners because they are labels, not layout surfaces.

## Components

- Agent rail: compact names only, with one small availability dot. Charlie is the fixed lead agent.
- Chat header: one floating agent control at the upper left and one settings control at the upper right.
- Composer: one low input field and one primary send action.
- App canvas: one 48 px navigation bar followed by an open work area.
- Tables: flat rows, strong scanning alignment, small status labels, and row actions at the far right.
- Forms: compact field groups, clear labels, and a fixed action footer when useful.
- Settings: a closed-by-default side drawer. Do not keep configuration in the main work area.

## Do's and Don'ts

- Do keep light and dark mode geometry identical.
- Do preserve focus outlines and reduced-motion behavior.
- Do let generated applications use the full canvas.
- Do keep the UI state clear without relying on color.
- Do not add a large product navigation header.
- Do not add subtitles to every agent row.
- Do not use gradients, glass effects, large shadows, or decorative cards.
- Do not make the accent color carry status meaning.
