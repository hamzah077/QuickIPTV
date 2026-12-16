# URROX Windows — Design System

Reference: the desktop mockup (dark cinematic home, graphite sidebar, red selection) + the iPad app.

## Color tokens (`Ui/Theme.cs`)
| Token | Dark | Light | Use |
|---|---|---|---|
| Bg | #08090B | #F6F6F7 | content canvas |
| Bg2 | #111318 | #FFFFFF | secondary surfaces |
| Sidebar | #E60D0F13 (over Mica) | #EBF0F0F2 | navigation |
| Card / CardHover | #16181D / #1F2228 | #FFF / #F0F0F2 | cards, segmented controls |
| Text / Text2 / Muted | #FFF / #A1A1AA / #71717A | #0B0B0C / #52525B / #8A8A93 | text hierarchy |
| Stroke | 9 % white | 10 % black | hairlines |
| Accent | #E5484D (URROX red) | same | selection tint, progress, live, focus on primary |
| AccentSoft | #5C7A1E22 | 18 % red | selected sidebar item |

Chrome over artwork/video (hero, player) always uses the fixed dark set `Dk` (white text, glass #73141619, stroke 18 % white).
Red is never used as a large background.

## Materials
* Window: Mica Alt (`DWMSBT_TABBEDWINDOW`) on Windows 11 22H2+, translucent sidebar over it; solid graphite on older Windows.
* Glass controls: circular translucent buttons with a 1 px light stroke (hero toolbar, player).
* Blur is not applied to surfaces (WPF blur is expensive); translucency + shading only.

## Typography
Segoe UI Variable Display (titles) / Text (UI), fallback Segoe UI. Icons: Segoe Fluent Icons (MDL2 fallback).
Page title 34 · Hero title 54 (logo preferred) · Section 22 SemiBold · Card 15 · Body 14.5 · Meta 13 · Small 12.

## Shapes
Posters 2:3, radius 10 · Continue/episode cards 16:9, radius 12 · Cards 12–14 · Sidebar items 10 · Capsule 25 (height 50).

## Motion (`Ui/Motion.cs`)
Fast 140 ms · Base 240 ms · Slow 420 ms · Hero 700 ms. Expo-out "spring without bounce". Frame-driven, interruptible
tweens on `CompositionTarget.Rendering` (display refresh rate). Windows "Animation effects" off ⇒ all motion jumps to the end.
Used for: sidebar width, page fade/rise, hero cross-fade + Ken Burns drift, teaser fade, poster hover lift (render
transform only), poster→details shared element and reverse, player open/close, panel expansion, volume popup, search activation.

## Components
Capsule (white Play/Resume) · Glass (round) · Soft / Ghost / AccentBtn · Nav (sidebar) · Segment · Switch · Field ·
Shelf (arrows, Shift+wheel, touch pan) · VPage · Poster / Continue / Channel cards · SeekBar · MediaSlider · menus/tooltips.
