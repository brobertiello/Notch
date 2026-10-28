# Design files

These are the artboards from the design canvas. Each `.dc.html` file is a self-contained
"Design Component": HTML markup with `{{holes}}`, `<sc-if>` / `<sc-for>` control flow, and a
`<script type="text/x-dc">` logic class. They need the canvas runtime (`support.js`) to render,
so open them as **source** — the markup gives exact layout, sizes, and colors; the script gives behavior.

| File | Status | Contents |
|---|---|---|
| `Prototype.dc.html` | **Chosen — build from this** | Interactive: tabs (A) + closed-notch live activities (D), all pages, settings, priority logic |
| `Main.dc.html` | Chosen direction (A) | Static Home page with tabs split around the camera |
| `Ears.dc.html` | Chosen direction (D) | Closed-notch states sheet: idle, music, timer, agent needs you, agent done, drag target |
| `Rail.dc.html` | Reference | Direction C — Agents page layout (session list + permission card) reused in the prototype |
| `Bento.dc.html` | Not chosen | Direction B — everything-at-once bento grid (kept for widget ideas: hourly weather, clipboard list) |
| `canvas.json` | — | Canvas layout index |

Where to look in `Prototype.dc.html`:
- `renderVals()` → `act` computation = the closed-notch priority resolver.
- `closedW` map = ear widths per activity.
- `MODULES` = tab sides and module descriptions; `moduleRows` / `generalRows` = Settings.
- Pomodoro tick logic in `componentDidMount`.

Mockups use Inter / JetBrains Mono as stand-ins; the app should use the system fonts (SF Pro / SF Mono).
Design revisions can continue in code — `tokens.json` is the source of truth from here on.
