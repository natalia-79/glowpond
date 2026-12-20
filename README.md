# GlowPond

A calm lotus pond and a quiet, safe space to rest. GlowPond is designed to be gentle on the senses and easy to understand: a soft, low-glare background, plain labels, predictable controls, and no pressure to keep up.

**Live:** https://natalia-79.github.io/glowpond/

## A calm place to be

- **Tranquil pond:** muted sage and slate-teal mist water, soft diffuse light, gentle lily pads, and a few slow-drifting lights. The centre of the pond stays open so your personal lotus is a restful focal point.
- **Plain, warm labels:** every button says what it does: **My Lotus**, **Breathe**, **Sounds**, **Comfort** and **Scene**. A short line under the buttons explains the choices.
- **One panel at a time:** opening a panel closes any other panel and softly dims the pond, so attention stays in one place. Press **Escape**, the close button, or tap outside to return to the pond.
- **Sounds start off:** there is never surprise audio. When you turn sounds on, they fade in gently, and **Quiet All** silences everything in one tap.

## Comfort settings

Open **Comfort** in the main bar to make the pond feel right for you. Your choices are remembered on your next visit.

- **Motion**
  - **Still:** no movement in the water, lights or petals.
  - **Gentle:** very slow, soothing movement (the default).
  - **Flowing:** a little livelier.
  - If your device asks for reduced motion, GlowPond starts in **Still**.
- **Colours**
  - **Soft Mist:** calm, low-glare dark sage (the default).
  - **Warm Paper:** soft, low-glare warm cream and muted sage for a light look.
  - **Clear Contrast:** a stronger-contrast palette with clearly readable text.
- **Text**
  - **Standard:** the default size.
  - **Extra Spacious:** larger text, more space between lines, slightly wider letter spacing and a clear sans-serif typeface.
- **Screen:** switch to full screen if you like.

## My Lotus

A gentle daily goal for your lotus, in three small steps:

1. **Pick or write a gentle intention**, such as "Unwind after work" or "Read peacefully".
2. **Choose an easy daily pace:** 2, 5, 10, 15 or 20 minutes.
3. **Tend your lotus whenever you're ready.** Use **Tend Lotus** to add a calm minute, or **Mark today complete**.

Your lotus sits in the centre of the pond inside a soft progress ring and opens through six stages: Resting Bud, Awakening, Unfurling, Blooming, Full Bloom and Radiant. Progress is counted as **Days visited**, never as a streak to protect. No rush: your lotus waits warmly, even if you take a break.

## Breathe

One tap on **Breathe** starts a calm rhythm: breathe in for 4 seconds, hold gently for 2, and breathe out slowly for 6. Words, a countdown and a progress bar guide you, so it works even when motion is set to **Still**. You can choose a **Slower pace** (6 · 3 · 9 seconds), **Pause**, or **Stop** at any time.

## Sounds

Open **Sounds** to turn on a warm pad, soft rain and occasional wind chimes, and to set each volume. Sounds always begin off.

## Scenes

**Scene** cycles through four painted moods: Soft Mist, Warm Dawn, Quiet Dusk and Moonlit Stillness. Every scene is drawn on the page, so nothing needs to load from elsewhere.

## Accessibility

- Touch targets are at least 48 pixels, with comfortable spacing.
- Clear focus outlines for keyboard use, and **Escape** closes the open panel.
- Buttons and panels describe their state to screen readers, and status changes are announced politely.
- Works on phones and desktops without sideways scrolling.

## Quick start

```bash
cd glowpond
npx serve web
```

Open the local URL, tap the water for soft ripples, and explore **My Lotus**, **Breathe**, **Sounds** and **Comfort**.

## Project layout

```
web/
  index.html        page structure, panels and comfort settings
  css/style.css     calm themes, text comfort and layout
  js/pond.js        pond drawing, lotus goals, breathing, sounds and scenes
  favicon.svg       lotus icon
  icons/            app icons
  manifest.json     web app manifest
```

## App store path (iOS + Android)

GlowPond is a static web app prepared for Capacitor.

```bash
npm install
npx cap init GlowPond com.glowpond.app --web-dir web
npx cap add ios
npx cap add android
npx cap sync
```

## License

MIT
