/// The settings page, inside the program so there's nothing to install beside it.
/// It's an ordinary page: it asks for /state every 2 seconds and sends one change
/// at a time to /change. Text from the mixer only ever goes in as text.
enum WebPage {
static let html = #"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#121416">
<title>MixingSurface settings</title>
<link rel="icon" href="/icon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/page.css">
</head>
<body>
<header>
  <h1>MixingSurface</h1>
  <p id="status" aria-live="polite">Connecting…</p>
</header>
<noscript><p class="problem">This page needs JavaScript.</p></noscript>
<main hidden id="main">
  <div id="problems" aria-live="polite"></div>

  <section id="show-lock-bar" aria-labelledby="show-lock-t">
    <label class="switch"><input type="checkbox" id="show-lock"><span id="show-lock-t">Show Lock</span></label>
    <p class="note" id="show-lock-note"></p>
  </section>

  <section id="configurations" aria-labelledby="configurations-h">
    <h2 id="configurations-h">Configurations</h2>
    <div id="saved"></div>
    <div class="pair">
      <button id="save" type="button">Save…</button>
      <button id="open" type="button">Load from file…</button>
    </div>
    <button id="open-parts" type="button" class="wide">Load parts from file…</button>
    <a id="export-current" class="btn wide" href="/configuration" download="MixingSurface.json">Export current configuration</a>
    <p class="note">Downloads a .json file you can save to your device or Dropbox.</p>
    <input id="file" type="file" accept=".json,application/json" hidden>
  </section>

  <section id="mixer" aria-labelledby="mixer-h">
    <h2 id="mixer-h">Mixer</h2>
    <p class="field-label">Make</p>
    <div id="makes" class="pair" role="group" aria-label="Make"></div>
    <p class="field-label">Profile</p>
    <div id="profiles" class="pair" role="group" aria-label="Profile"></div>
    <div class="row tall">
      <label for="address">IP address</label>
      <span class="with"><input id="address" inputmode="decimal" autocomplete="off" autocorrect="off" spellcheck="false" maxlength="15" placeholder="192.168.1.60"><button id="connect" type="button">Connect</button></span>
    </div>
    <button id="find" type="button" class="wide">Find mixers</button>
    <div id="found" aria-live="polite"></div>
    <div id="midi-row" class="row"><label for="midi">MIDI channel</label><select id="midi"></select></div>
    <div id="law-row" class="row"><label for="law">NRPN fader law</label><select id="law"><option value="automatic">Automatic</option><option value="linear">Linear taper</option><option value="audio">Audio taper</option></select></div>
    <p class="note" id="mixer-note"></p>
  </section>

  <section id="faders" aria-labelledby="faders-h">
    <h2 id="faders-h">Layers</h2>
    <div id="layers" role="group" aria-label="Layer"></div>
    <div class="row"><label for="layer-name">Layer name</label><input id="layer-name" maxlength="40" autocomplete="off"></div>
    <div id="strips"></div>
    <p class="note">Tap a strip to change it.</p>
    <label class="switch"><input type="checkbox" id="keep-lr"><span id="keep-lr-t"></span></label>
    <p class="note" id="keep-lr-note"></p>
    <div id="follow-row"><label class="switch"><input type="checkbox" id="follow"><span id="follow-t"></span></label>
    <p class="note" id="follow-note"></p>
    <button id="steal" type="button" class="wide">Steal SQ layers…</button></div>
    <details><summary>How names, colours and sends buses work</summary><p class="note" id="strips-note"></p></details>
    <button id="restore" type="button" class="wide">Restore standard layers…</button>
  </section>

  <section id="buttons" aria-labelledby="buttons-h">
    <h2 id="buttons-h">Buttons and knobs</h2>
    <div id="jobs"></div>
    <p class="note" id="jobs-note"></p>
    <button id="standard-jobs" type="button" class="wide">Standard buttons and knobs</button>
  </section>

  <section id="pages" aria-labelledby="pages-h">
    <h2 id="pages-h">Channel pages</h2>
    <div class="row"><label for="page-set">Pages for</label><select id="page-set"></select></div>
    <div class="row"><label for="page-n">Page</label><select id="page-n"></select></div>
    <div class="row"><label for="page-name">Page name</label><input id="page-name" maxlength="24" autocomplete="off"></div>
    <div id="page-knobs"></div>
    <button id="page-add" type="button" class="wide">Add a page after this one</button>
    <button id="page-remove" type="button" class="wide">Remove this page</button>
    <p class="note" id="pages-note"></p>
    <button id="standard-pages" type="button" class="wide">Standard pages</button>
  </section>

  <section id="options" aria-labelledby="options-h">
    <h2 id="options-h">Options</h2>
    <label class="switch"><input type="checkbox" id="names"><span id="names-t"></span></label>
    <p class="note" id="names-note"></p>
    <label class="switch"><input type="checkbox" id="meters"><span id="meters-t"></span></label>
    <p class="note" id="meters-note"></p>
    <div id="soft-keys-row"><label class="switch"><input type="checkbox" id="soft-keys"><span id="soft-keys-t"></span></label>
    <p class="note" id="soft-keys-note"></p></div>
  </section>

  <section id="personal-mix" aria-labelledby="pmix-h">
    <h2 id="pmix-h">Personal Mix (Phones)</h2>
    <label class="switch"><input type="checkbox" id="pmix-enabled"><span id="pmix-enabled-t">Enable Personal Mix for band phones</span></label>
    <p class="note" id="pmix-status"></p>
    <div id="pmix-share" class="pmix-share">
      <div id="pmix-qr" class="pmix-qr" aria-label="QR code for Personal Mix"></div>
      <div id="pmix-urls" class="pmix-urls"></div>
    </div>
    <div class="row"><label for="pmix-maxdb">Max level cap</label><select id="pmix-maxdb">
      <option value="-6">-6 dB</option>
      <option value="-3">-3 dB</option>
      <option value="0">0 dB (recommended)</option>
      <option value="3">+3 dB</option>
      <option value="6">+6 dB</option>
      <option value="10">+10 dB (no cap)</option>
    </select></div>
    <label class="switch"><input type="checkbox" id="pmix-master"><span>Allow performers to adjust their Aux master</span></label>
    <label class="switch"><input type="checkbox" id="pmix-pan"><span>Allow stereo send pan (on linked stereo Auxes)</span></label>
    <label class="switch"><input type="checkbox" id="pmix-mute"><span>Allow send mutes</span></label>
    <label class="switch"><input type="checkbox" id="pmix-sub"><span>Include subgroups</span></label>
    <label class="switch"><input type="checkbox" id="pmix-fxr"><span>Include FX returns</span></label>
    <div class="row"><label for="pmix-chmode">Channels shown</label><select id="pmix-chmode">
      <option value="auto">Auto (named or active)</option>
      <option value="first32">First 32 inputs</option>
      <option value="first64">First 64 inputs</option>
      <option value="all">All 128 inputs</option>
    </select></div>
    <div class="pair">
      <button id="pmix-eng-pin" type="button">Set Engineer PIN…</button>
      <button id="pmix-eng-clear" type="button" hidden>Clear Engineer PIN</button>
    </div>
    <details id="pmix-aux-box"><summary>Per-Aux mixes and PINs</summary><div id="pmix-auxes"></div></details>
  </section>

  <section id="tools" aria-labelledby="tools-h">
    <h2 id="tools-h">Control surface and connection</h2>
    <div class="row tall"><label for="surface-model">Control surface</label><select id="surface-model"></select></div>
    <p class="note" id="surface-note"></p>
    <div class="row tall"><label for="port">MIDI port</label><select id="port"></select></div>
    <label class="switch"><input type="checkbox" id="needs-touch"><span id="needs-touch-t"></span></label>
    <p class="note" id="needs-touch-note"></p>
    <button id="pause-mixer" type="button" class="wide">Pause mixer link</button>
    <p class="note" id="pause-note"></p>
    <button id="reconnect" type="button" class="wide">Reconnect</button>
    <p class="note">Reopens the connections to the mixer and the Extender. No levels are sent to the mixer.</p>
    <button id="resend" type="button" class="wide">Resend everything to the Extender</button>
    <p class="note">Redraws the displays and lights, and puts the motors back on the mixer's levels.</p>
    <details id="monitor-box">
      <summary>Live monitor</summary>
      <div class="mon-bar">
        <div class="pair" role="group" aria-label="Monitor detail">
          <button id="mon-simple" type="button" aria-pressed="true">Simple</button>
          <button id="mon-advanced" type="button" aria-pressed="false">Advanced</button>
        </div>
        <div class="pair">
          <select id="mon-source" aria-label="Source">
            <option value="">All sources</option>
            <option value="extender">Extender</option>
            <option value="mixer">Mixer</option>
            <option value="native">Native</option>
            <option value="bridge">Bridge</option>
          </select>
          <select id="mon-dir" aria-label="Direction">
            <option value="">All directions</option>
            <option value="tx">TX</option>
            <option value="rx">RX</option>
            <option value="sys">Status</option>
          </select>
        </div>
        <input id="mon-search" type="search" placeholder="Filter events or hex…" autocomplete="off">
        <div class="pair three">
          <button id="mon-pause" type="button">Pause</button>
          <button id="mon-clear" type="button">Clear</button>
          <button id="mon-copy" type="button">Copy</button>
        </div>
        <p class="note" id="mon-stats">0 msg/s</p>
      </div>
      <div id="mon-list" role="listbox" aria-label="Live monitor events"></div>
      <pre id="mon-raw">Tap an event to inspect raw bytes.</pre>
    </details>
    <details id="log-box"><summary>Log</summary><pre id="log" tabindex="0"></pre><button id="copy-log" type="button">Copy log</button></details>
  </section>
</main>
<footer><span id="version"></span> <a id="error-list" target="_blank" rel="noreferrer">Error list</a></footer>

<dialog id="strip" aria-labelledby="strip-h">
  <form method="dialog">
    <h2 id="strip-h"></h2>
    <p id="strip-locked" class="note" hidden>This strip is kept for Master LR.</p>
    <div class="row" id="strip-channel-row"><label for="strip-channel">Controls</label><select id="strip-channel"></select></div>
    <div class="row"><label for="strip-name">Display name</label><input id="strip-name" maxlength="40" autocomplete="off"></div>
    <fieldset id="strip-colours"><legend>Colour</legend><div></div></fieldset>
    <div class="row"><label for="strip-bus">Sends bus</label><select id="strip-bus"></select></div>
    <p class="note">The sends bus is the same on every layer.</p>
    <div class="actions"><button value="cancel" formnovalidate>Cancel</button><button value="save" class="main">Save</button></div>
  </form>
</dialog>
<dialog id="save-as" aria-labelledby="save-as-h">
  <form method="dialog">
    <h2 id="save-as-h">Save configuration</h2>
    <p class="note">Saves the mixer, its address and options, and the layers, names and colours for both SQ and CQ. It never includes levels or anything else that’s on the mixer.</p>
    <div class="row tall"><label for="save-name">Name</label><input id="save-name" maxlength="60" autocomplete="off" placeholder="The venue or the band"></div>
    <div class="actions"><button value="cancel" formnovalidate>Cancel</button><button value="save" class="main">Save</button></div>
  </form>
</dialog>
<dialog id="cfg-actions" aria-labelledby="cfg-h">
  <form method="dialog">
    <h2 id="cfg-h"></h2>
    <p id="cfg-text"></p>
    <p class="note" id="cfg-export-note">Export saves a .json file you can store on this device or in Dropbox.</p>
    <div class="actions">
      <button id="cfg-load" type="button" class="main">Load all</button>
      <button id="cfg-parts" type="button">Load parts…</button>
      <a id="cfg-export" class="btn" download>Export .json file</a>
      <button id="cfg-share" type="button" hidden>Share…</button>
      <button id="cfg-delete" type="button">Delete</button>
      <button value="cancel" formnovalidate>Cancel</button>
    </div>
  </form>
</dialog>
<dialog id="load-parts" aria-labelledby="parts-h">
  <form method="dialog">
    <h2 id="parts-h"></h2>
    <p class="note" id="parts-note"></p>
    <div id="parts-list"></div>
    <div class="pair">
      <button id="parts-all" type="button">Select all</button>
      <button id="parts-none" type="button">Select none</button>
    </div>
    <div class="actions">
      <button value="cancel" formnovalidate>Cancel</button>
      <button id="parts-go" value="load" class="main" disabled>Load</button>
    </div>
  </form>
</dialog>
<dialog id="ask" aria-labelledby="ask-h"><form method="dialog"><h2 id="ask-h"></h2><p id="ask-text"></p><div class="actions" id="ask-buttons"></div></form></dialog>
<dialog id="admin-lock" aria-labelledby="admin-lock-h">
  <form method="dialog" id="admin-lock-form">
    <h2 id="admin-lock-h">Engineer PIN</h2>
    <p class="note">Enter the Engineer PIN to access MixingSurface settings.</p>
    <input id="admin-pin-input" type="password" inputmode="numeric" maxlength="12" autocomplete="off" placeholder="PIN">
    <p id="admin-pin-err" class="note" hidden></p>
    <div class="actions"><button id="admin-pin-go" type="submit" class="main">Unlock</button></div>
  </form>
</dialog>
<div id="toast" role="alert" hidden></div>
<script src="/page.js"></script>
</body>
</html>
"""#

static let css = #"""
:root { color-scheme: dark; --ground: #121416; --panel: #1c1f23; --raised: #2a2e34; --line: #3a3f47; --ink: #f1f3f5; --soft: #adb4bd; --accent: #7cc7ff; --bad: #ff8f85; --good: #62dd8c; --warn: #f2ba49 }
* { box-sizing: border-box; min-width: 0 }
[hidden] { display: none !important }
html { -webkit-text-size-adjust: 100%; text-size-adjust: 100% }
body { margin: 0 auto; max-width: 1080px; padding: max(16px, env(safe-area-inset-top)) max(16px, env(safe-area-inset-right)) max(24px, env(safe-area-inset-bottom)) max(16px, env(safe-area-inset-left)); background: var(--ground); color: var(--ink); font: 16px/1.45 -apple-system, system-ui, "Segoe UI", Roboto, sans-serif; overflow-x: clip }
h1 { margin: 0; font-size: 24px; line-height: 1.1 }
h2 { margin: 0 0 12px; font-size: 19px; line-height: 1.2 }
p { margin: 0 }
header { margin-bottom: 16px }
#status { margin-top: 6px; color: var(--soft) }
#status b { font-weight: 600; color: var(--ink) }
#status i { display: inline-block; width: 10px; height: 10px; margin-right: 6px; border-radius: 50%; background: var(--bad) }
#status i.on { background: var(--good) }
#status i.warn { background: var(--warn) }
#status span { display: inline-block; margin-right: 16px }
#show-lock-bar.locked { border: 1px solid var(--warn); background: #262115 }
#show-lock-bar .note { margin-bottom: 0 }
.mon-bar { display: grid; gap: 8px; margin-bottom: 10px }
.mon-bar .note { margin: 0 }
#mon-list { max-height: 280px; overflow: auto; margin-bottom: 10px; border-radius: 8px; background: #08090a; padding: 4px }
#mon-list button { display: grid; grid-template-columns: 4.9em 1.9em 5em minmax(0, 1fr); gap: 6px; align-items: baseline; width: 100%; min-height: 32px; padding: 5px 8px; border: 0; border-radius: 6px; background: transparent; text-align: left; font: 13px/1.35 ui-monospace, Menlo, Consolas, monospace }
#mon-list button:hover { background: #171a1f }
#mon-list button[aria-selected=true] { background: #1d3a4f }
#mon-list .adv { opacity: .65 }
#mon-list .d-tx { color: var(--accent); font-weight: 600 }
#mon-list .d-rx { color: var(--good); font-weight: 600 }
#mon-list .d-sys { color: var(--warn); font-weight: 600 }
#mon-list .src { color: var(--soft) }
#mon-list .msg { font-family: -apple-system, system-ui, "Segoe UI", Roboto, sans-serif; overflow-wrap: anywhere }
#mon-raw { max-height: 110px }
main { display: grid; gap: 16px }
section { padding: 16px; border-radius: 14px; background: var(--panel) }
.row { display: grid; grid-template-columns: minmax(0, 8.5em) minmax(0, 1fr); align-items: center; gap: 10px; margin-block: 10px }
.with { display: flex; gap: 8px }
.with input { flex: 1 }
.note { margin: 4px 0 14px; color: var(--soft); font-size: 14px }
button, input, select { min-height: 44px; border: 1px solid var(--line); border-radius: 10px; background: var(--raised); color: inherit; font: inherit }
input, select { width: 100%; padding: 0 12px }
button { padding: 8px 14px; cursor: pointer }
button.wide { display: block; width: 100%; margin-block: 10px }
button.main { border-color: var(--accent); background: var(--accent); color: #08131c; font-weight: 600 }
.btn { display: inline-flex; align-items: center; justify-content: center; min-height: 44px; padding: 8px 14px; border: 1px solid var(--line); border-radius: 10px; background: var(--raised); color: var(--ink); font: inherit; text-decoration: none; cursor: pointer }
.btn.wide { display: flex; width: 100%; margin-block: 10px }
button:disabled, input:disabled, select:disabled { opacity: .5; cursor: default }
:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px }
a { color: var(--accent) }
.pair { display: grid; grid-template-columns: 1fr 1fr; gap: 8px }
.pair.three, #profiles.three { grid-template-columns: repeat(3, 1fr) }
#profiles.one { grid-template-columns: 1fr }
.pair.four { grid-template-columns: repeat(4, 1fr) }
.field-label { margin: 10px 0 6px; font-size: 14px; color: var(--soft) }
#makes { margin-bottom: 4px }
#profiles { margin-bottom: 8px }
@media (max-width: 520px) { .pair.four { grid-template-columns: 1fr 1fr } }
[aria-pressed=true] { border-color: var(--accent); background: #1d3a4f; font-weight: 600 }
#found:not(:empty) { margin-bottom: 12px }
#saved:not(:empty) { margin-bottom: 12px }
#found button, #saved button { display: flex; justify-content: space-between; gap: 12px; width: 100%; margin-top: 8px; text-align: left; overflow-wrap: anywhere }
#saved button { flex-wrap: wrap; gap: 0 12px }
#saved button:first-child { margin-top: 0 }
#found button span:last-child, #saved button span:last-child { flex: none; color: var(--soft) }
#layers { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 8px }
#layers button { padding: 6px 4px; font-size: 13px; line-height: 1.25; overflow: hidden; text-overflow: ellipsis }
#layers b { display: block; font-size: 17px }
#layers .now b::after { content: ""; display: inline-block; width: 8px; height: 8px; margin-left: 6px; border-radius: 50%; background: var(--good); vertical-align: 2px }
#strips { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 8px; margin: 14px 0 6px }
#strips button { display: grid; gap: 6px; padding: 8px 6px; text-align: center }
#strips small { color: var(--soft); font-size: 13px; line-height: 1.25; overflow-wrap: anywhere }
#strips b { display: grid; place-content: center; height: 52px; border-radius: 6px; font: 600 15px/1.2 ui-monospace, Menlo, Consolas, monospace; white-space: pre; overflow: hidden }
.c0 { background: #08090a; color: #7d848d } .c1 { background: #ff5a4f; color: #1c0302 } .c2 { background: #4fdd70; color: #03170a } .c3 { background: #ffe04a; color: #1c1700 }
.c4 { background: #6f97ff; color: #030a20 } .c5 { background: #f573e0; color: #210019 } .c6 { background: #55e1ee; color: #021a1d } .c7 { background: #f4f6f8; color: #111 }
.switch { display: grid; grid-template-columns: auto minmax(0, 1fr); align-items: center; gap: 12px; min-height: 44px; cursor: pointer }
.switch input { appearance: none; position: relative; width: 50px; min-height: 30px; height: 30px; margin: 0; padding: 0; border-radius: 15px }
.switch input::after { content: ""; position: absolute; top: 3px; left: 3px; width: 22px; height: 22px; border-radius: 50%; background: var(--soft); transition: left .15s }
.switch input:checked { border-color: var(--accent); background: var(--accent) }
.switch input:checked::after { left: 23px; background: #08131c }
summary { min-height: 44px; padding-top: 10px; cursor: pointer; color: var(--accent) }
pre { max-height: 300px; margin: 0 0 10px; padding: 10px; overflow: auto; border-radius: 8px; background: #08090a; font: 13px/1.45 ui-monospace, Menlo, Consolas, monospace; white-space: pre-wrap; overflow-wrap: anywhere }
.problem { padding: 14px 16px; border: 1px solid var(--bad); border-radius: 14px; background: #33191a }
.problem + .problem { margin-top: 10px }
.problem p { margin-bottom: 8px; overflow-wrap: anywhere }
.problem div { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 14px }
#toast { position: fixed; z-index: 9; inset: auto 12px max(12px, env(safe-area-inset-bottom)); max-width: 620px; margin: auto; box-shadow: 0 8px 30px #000a }
dialog { width: min(480px, calc(100vw - 24px)); max-height: calc(100dvh - 24px); padding: 18px; overflow: auto; border: 1px solid var(--line); border-radius: 18px; background: var(--panel); color: var(--ink) }
dialog::backdrop { background: #000a }
fieldset { margin: 14px 0; padding: 0; border: 0 }
legend { margin-bottom: 8px; padding: 0 }
fieldset div { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px }
fieldset label { position: relative; display: grid; place-content: center; min-height: 44px; border-radius: 10px; font-size: 15px; cursor: pointer }
fieldset label.auto { border: 1px solid var(--line); background: var(--raised); text-align: center; line-height: 1.15 }
fieldset .c0 { border: 1px solid var(--line) }
fieldset input { position: absolute; inset: 0; width: 100%; height: 100%; margin: 0; opacity: 0; cursor: pointer }
fieldset label:has(:checked) { outline: 3px solid var(--ink); outline-offset: 2px }
fieldset label:has(:focus-visible) { outline: 3px solid var(--accent); outline-offset: 2px }
.actions { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 10px; margin-top: 18px }
#parts-list { display: grid; gap: 10px; margin: 12px 0 14px }
.part-row { display: grid; grid-template-columns: auto minmax(0, 1fr); align-items: start; gap: 10px; min-height: 44px; cursor: pointer }
.part-row input { width: 22px; height: 22px; min-height: 22px; margin: 2px 0 0; padding: 0; accent-color: var(--accent) }
.part-row strong { display: block; line-height: 1.25 }
.part-row small { display: block; color: var(--soft); font-size: 13px; line-height: 1.3 }
#cfg-export-note { margin: 10px 0 0 }
footer { margin-top: 18px; color: var(--soft); font-size: 14px }
footer a { margin-left: 12px }
.stale main { opacity: .45 }
.pmix-share { display: flex; flex-wrap: wrap; gap: 14px; align-items: center; margin: 10px 0 14px }
.pmix-qr { width: 132px; height: 132px; padding: 6px; border-radius: 10px; background: #fff; flex: none; display: grid; place-items: center }
.pmix-qr svg { width: 100%; height: 100%; display: block }
.pmix-urls { display: grid; gap: 6px; min-width: 0; flex: 1 }
.pmix-urls a { overflow-wrap: anywhere; font-weight: 600 }
#pmix-auxes { display: grid; gap: 8px; margin-top: 8px }
.pmix-aux-row { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; gap: 8px; align-items: center; padding: 8px; border-radius: 10px; background: var(--raised) }
.pmix-aux-row .name-col { display: grid; gap: 4px }
.pmix-aux-row small { color: var(--soft); font-size: 12px }
.pmix-aux-row input[type="text"] { min-height: 36px; font-size: 14px }
.pmix-aux-row button { min-height: 36px; padding: 4px 10px; font-size: 13px }
@media (max-width: 460px), (min-width: 820px) { .tall { grid-template-columns: minmax(0, 1fr); gap: 4px } }
@media (max-width: 460px) {
  #ask .actions, #cfg-actions .actions { flex-direction: column }
  #ask [value="-1"], #cfg-actions [value="cancel"] { order: 9 }
}
@media (min-width: 820px) {
  main { grid-template-columns: minmax(0, 5fr) minmax(0, 7fr); align-items: start }
  main { grid-template-rows: auto auto auto auto auto 1fr }
  #problems { grid-area: 1 / 1 / 2 / -1 } #problems:empty { display: none }
  #show-lock-bar { grid-area: 2 / 1 / 3 / -1 }
  #configurations { grid-area: 3 / 1 } #mixer { grid-area: 4 / 1 } #options { grid-area: 5 / 1 } #personal-mix { grid-area: 6 / 1 } #tools { grid-area: 7 / 1; align-self: start }
  #faders { grid-area: 3 / 2 / span 5; align-self: start }
}
@media (prefers-reduced-motion: reduce) { * { transition: none !important } }
"""#

static let js = #"""
'use strict';
const $ = id => document.getElementById(id);
let s = null;               // what the Raspberry Pi said last
let said = '';              // the same, as text, to see whether anything changed
let layer = null;           // the layer being looked at
let following = false;      // whether those are the mixer's own
let turn = 0, misses = 0, timer = 0, editing = null;
let monAdvanced = false, monPaused = false, monTimer = 0, monData = null, monSelected = null;

function el(tag, set = {}, ...inside) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(set)) k in e ? e[k] = v : e.setAttribute(k, v);
  e.append(...inside);
  return e;
}

// Talking to the Raspberry Pi

let adminToken = localStorage.getItem('ms_admin_tok') || '';
function apiHeaders(extra = {}) {
  return Object.assign({}, adminToken ? { 'X-Admin-Token': adminToken } : {}, extra);
}
async function ask(change) {
  const mine = ++turn, stop = new AbortController(), late = setTimeout(() => stop.abort(), 5000);
  clearTimeout(timer);
  let heard = null;
  try {
    const r = await fetch(change ? '/change' : '/state', change
      ? { method: 'POST', headers: apiHeaders({ 'Content-Type': 'application/json' }), body: JSON.stringify(change), signal: stop.signal }
      : { headers: apiHeaders(), signal: stop.signal });
    if (r.status === 401) {
      clearTimeout(late);
      if (!$('admin-lock').open) { $('admin-pin-input').value = ''; $('admin-pin-err').hidden = true; $('admin-lock').showModal() }
      return;
    }
    if (r.ok) heard = await r.text();
    else if (change && s) toast(s.notMade, change.what + ': ' + r.status);
    misses = r.ok || change ? 0 : misses + 1;
  } catch { misses = change ? 3 : misses + 1 }
  clearTimeout(late);
  const news = heard !== null && (change || heard !== said) ? JSON.parse(heard) : null;
  if (change && news?.refused) toast(news.refused);
  if (mine !== turn) return;                    // something newer is on its way
  if (news) { said = heard; s = news; show() }
  offline(misses > 1);
  if (!document.hidden) timer = setTimeout(ask, s && s.searching ? 400 : misses ? 1000 : 2000);
}
$('admin-lock-form').onsubmit = async e => {
  e.preventDefault();
  const pin = $('admin-pin-input').value.trim();
  const r = await fetch('/auth', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ pin }) });
  const d = await r.json().catch(() => ({ ok: false }));
  if (!r.ok || !d.ok) {
    $('admin-pin-err').hidden = false;
    $('admin-pin-err').textContent = (d.error ? d.error.code + ': ' + d.error.summary : 'Wrong PIN.');
    return;
  }
  adminToken = d.token || '';
  localStorage.setItem('ms_admin_tok', adminToken);
  $('admin-lock').close();
  ask();
};
const set = (what, more) => ask({ what, mixer: s.mixer, ...more });
document.addEventListener('visibilitychange', () => { if (!document.hidden) { ask(); if ($('monitor-box').open && !monPaused) readMonitor() } });

let away = false;
function offline(yes) {
  if (yes === away) return;                     // said once, not every second
  away = yes;
  document.body.classList.toggle('stale', yes);
  if (yes) {
    $('status').textContent = 'No answer from the Raspberry Pi. Trying again…';
    if (s) { toast(s.noAnswer); $('toast').dataset.away = 1 }
    return;
  }
  if ($('toast').dataset.away) $('toast').hidden = true;
  drawn.delete('status'); show();
}

// Problems

function problem(p, more) {
  const details = more ? p.details.replace(/^Details: .*$/m, () => 'Details: ' + more) : p.details;
  const tip = 'Look this error code up on the MixingSurface error list: ' + s.errorList;
  return el('div', { className: 'problem', title: tip },
    el('p', {}, el('strong', {}, p.summary), ' ' + p.hint),
    el('div', {}, el('span', {}, 'Error code: ' + p.code),
      el('button', { type: 'button', onclick: e => copy(details, e.currentTarget) }, 'Copy Error Details'),
      el('a', { href: s.errorList, target: '_blank', rel: 'noreferrer' }, 'Error list')));
}
function toast(p, more) {
  const t = $('toast'), box = problem(p, more);
  delete t.dataset.away;
  box.lastChild.append(el('button', { type: 'button', onclick: () => { t.hidden = true } }, 'Close'));
  t.replaceChildren(box);
  t.hidden = false;
}
// The page isn't on https, so browsers leave out the newer way to copy.
function copy(text, button) {
  const box = el('textarea', { value: text, readOnly: true }), was = button.dataset.was || button.textContent;
  button.dataset.was = was;
  button.after(box);
  box.select(); box.setSelectionRange(0, text.length);
  let ok = false;
  try { ok = document.execCommand('copy') } catch { }
  box.remove();
  button.textContent = ok ? 'Copied' : 'Couldn’t copy';
  setTimeout(() => { button.textContent = was }, 1500);
}

// Drawing. Only what changed is touched, and never a field that's in use.

const drawn = new Map();
function redo(id, data, draw) {
  const t = JSON.stringify(data);
  if (drawn.get(id) === t) return;
  drawn.set(id, t);
  // A keyboard user stays on the button they were on.
  const box = $(id), was = [...box.querySelectorAll('button')].indexOf(document.activeElement);
  box.replaceChildren(...draw());
  if (was >= 0) box.querySelectorAll('button')[was]?.focus();
}
// Tapping a button on an iPhone leaves the field that was in use as it is. What
// was typed there belongs to what was on screen, so it's sent before that changes.
function leave() { if (document.activeElement?.matches('input:not([type=checkbox]), select')) document.activeElement.blur() }
const busy = e => document.activeElement === e;
function put(id, value) { const e = $(id); if (!busy(e) && e.value !== value) e.value = value }
function tick(id, on, words, note) {
  $(id).checked = on; $(id + '-t').textContent = words; $(id + '-note').textContent = note;
}
const options = list => list.map(([value, text]) => el('option', { value }, text));
const jobId = key => 'job-' + key.replace(' ', '-');
const channel = id => s.channels.find(c => c.id === id);
let pageSet = 'input', pageN = 0;        // which of the channel pages is being edited
const pagesShown = () => s.channelPages.find(p => p.set === pageSet) || s.channelPages[0];
const setPage = (what, more) => set(what, { text: pageSet, number: pageN, ...more });
const at = (l, i) => s.keepLR && i === 7 ? 'lr' : s.layers[l].strips[i];
const nameOf = c => s.labels[c.id]?.name || c.mixerName || c.name;
const colourOf = c => s.labels[c.id]?.colour ?? c.mixerColour ?? 7;

function show() {
  // The mixer's own layers come in another number of parts, so start where the Extender is.
  if (layer === null || layer >= s.layers.length || following !== s.followsMixer) layer = s.layer;
  following = s.followsMixer;
  const locked = !!s.showLocked;
  $('main').hidden = false;
  redo('status', [s.online, s.paused, locked, s.scene, s.mixerName, s.law, s.extender, s.sends, s.spilled, s.layer, s.layerTitles[s.layer]], () => {
    const mixerDot = s.paused ? 'warn' : s.online ? 'on' : '';
    const mixerState = s.paused ? ' paused' : s.online ? ` connected, ${s.law} taper${s.scene ? ', Scene ' + s.scene : ''}` : ' not connected';
    const items = [
      el('span', {}, el('i', { className: mixerDot }), el('b', {}, s.mixerName), mixerState),
      el('span', {}, el('i', { className: s.extender ? 'on' : '' }), el('b', {}, 'Extender'), s.extender ? ` connected, layer ${s.followsMixer ? s.layerTitles[s.layer] : s.layer + 1}${s.sends ? ', sends to ' + s.sends : ''}${s.spilled ? ', ' + s.spilled + '’s sends spilled' : ''}` : ' not connected')
    ];
    if (locked) items.push(el('span', {}, el('i', { className: 'warn' }), el('b', {}, 'Show Lock'), ' on'));
    return items;
  });
  redo('problems', s.problems, () => s.problems.map(p => problem(p)));
  tick('show-lock', locked, s.words.showLock, s.words.showLockNote);
  $('show-lock-bar').classList.toggle('locked', locked);

  if (s.make && s.format) lastProfileByMake[s.make] = s.format;
  redo('makes', [s.makes, s.make, locked], () => (s.makes || []).map(mk =>
    el('button', { type: 'button', 'aria-pressed': s.make === mk.id, disabled: locked, onclick: () => pickMake(mk) }, mk.name)));
  const activeMake = (s.makes || []).find(mk => mk.id === s.make) || (s.makes || [])[0];
  const profList = activeMake ? activeMake.profiles : [];
  $('profiles').className = profList.length === 1 ? 'pair one' : profList.length === 3 ? 'pair three' : 'pair';
  redo('profiles', [profList, s.format, locked], () => profList.map(p =>
    el('button', { type: 'button', 'aria-pressed': s.format === p.id, disabled: locked, onclick: () => pickProfile(p.id) }, p.name)));
  put('address', s.address);
  $('address').disabled = locked;
  $('connect').disabled = locked;
  $('find').disabled = s.searching;
  $('find').textContent = s.searching ? 'Searching…' : 'Find mixers';
  redo('found', [s.found, s.searching, s.searchProblem, s.mixer, s.address, locked], found);
  $('midi-row').hidden = s.mixer === 'dmix';
  $('law-row').hidden = s.mixer === 'dmix';
  redo('midi', 1, () => options(Array.from({ length: 16 }, (_, i) => [i + 1, i + 1])));
  put('midi', String(s.midiChannel));
  $('midi').disabled = locked || s.midiChannelFixed;
  put('law', s.lawChoice);
  $('law').disabled = locked || !s.hasFaderLaw;
  $('mixer-note').textContent = s.words.mixer;

  $('open').disabled = locked;
  $('open-parts').disabled = locked;
  const activeCfg = s.configurations.find(c => c.current);
  $('export-current').download = (activeCfg ? activeCfg.name : 'MixingSurface-' + s.mixer.toUpperCase()) + '.json';
  redo('saved', [s.configurations, locked], configurations);

  redo('layers', [s.layerTitles, layer, s.layer, !!s.extender], () => s.layers.map((l, i) =>
    el('button', { type: 'button', className: s.extender && i === s.layer ? 'now' : '', 'aria-pressed': i === layer, title: s.extender && i === s.layer ? 'On the Extender now' : '',
      onclick: () => { leave(); layer = i; show() } }, el('b', {}, s.layerHeads[i]), l.name)));
  put('layer-name', s.layers[layer].name);
  $('layer-name').disabled = locked || s.followsMixer;
  redo('strips', [layer, s.layers[layer], s.keepLR, s.labels, s.channels, s.buses, locked], strips);
  tick('keep-lr', s.keepLR, s.words.keepLR, s.words.keepLRNote);
  $('keep-lr').disabled = locked;
  $('follow-row').hidden = s.mixer !== 'sq';
  tick('follow', s.follow, s.words.follow, s.words.followNote);
  $('follow').disabled = locked;
  $('steal').disabled = locked || !s.steal;
  $('restore').disabled = locked;
  $('strips-note').textContent = s.words.strips;

  tick('names', s.readsNames, s.words.readNames, s.words.readNamesNote);
  $('names').disabled = locked;
  tick('meters', s.showsMeters, s.words.meters, s.words.metersNote);
  $('meters').disabled = locked || !s.metersAllowed;
  $('soft-keys-row').hidden = !s.hasSoftKeys;
  tick('soft-keys', s.softKeys, s.words.softKeys, s.words.softKeysNote);
  $('soft-keys').disabled = locked || !s.hasSoftKeys;

  $('buttons-h').textContent = s.words.jobs;
  redo('jobs', [s.jobs.map(r => [r.key, r.title, r.standard]), s.jobChoices], () => s.jobs.map(r => el('div', { className: 'row' },
    el('label', { htmlFor: jobId(r.key) }, r.title),
    el('select', { id: jobId(r.key), onchange: e => { e.target.blur(); set('job', { text: r.key, job: e.target.value }) } },
      ...options(s.jobChoices.map(c => [c.id, c.name + (c.id === r.standard ? ' (standard)' : '')]))))));
  for (const r of s.jobs) { put(jobId(r.key), r.job); $(jobId(r.key)).disabled = locked }
  $('standard-jobs').disabled = locked;
  $('jobs-note').textContent = s.words.jobsNote;

  const pages = pagesShown();
  pageN = Math.min(pageN, pages.pages.length - 1);
  $('pages-h').textContent = s.words.pages;
  redo('page-set', s.channelPages.map(p => [p.set, p.title]), () => options(s.channelPages.map(p => [p.set, p.title])));
  put('page-set', pages.set);
  redo('page-n', pages.pages.map(p => p.name), () => options(pages.pages.map((p, i) => [String(i), `${i + 1}: ${p.name}`])));
  put('page-n', String(pageN));
  put('page-name', pages.pages[pageN].name);
  $('page-name').disabled = locked;
  redo('page-knobs', [pages.set, pages.choices], () => pages.pages[0].knobs.map((_, i) => el('div', { className: 'row' },
    el('label', { htmlFor: 'page-knob-' + i }, 'Knob ' + (i + 2)),
    el('select', { id: 'page-knob-' + i, onchange: e => { e.target.blur(); setPage('pageKnob', { strip: i, name: e.target.value }) } },
      ...options([['', 'Nothing'], ...pages.choices.map(c => [c.id, c.name])])))));
  pages.pages[pageN].knobs.forEach((id, i) => { put('page-knob-' + i, id); $('page-knob-' + i).disabled = locked });
  $('page-add').disabled = locked || pages.pages.length >= s.mostPages;
  $('page-remove').disabled = locked || pages.pages.length < 2;
  $('standard-pages').disabled = locked || pages.standard;
  $('pages-note').textContent = s.words.pagesNote;

  redo('surface-model', s.surfaceModels || [], () => options((s.surfaceModels || []).map(x => [x.id, x.name])));
  put('surface-model', s.surfaceModel || 'xtouch_ext');
  $('surface-model').disabled = locked;
  $('surface-note').textContent = s.surfaceModel === 'icon_p1m'
    ? 'USB-C only: auto-selects Port 1 (leaves Port 4 free for iMAP). D4T displays use RGB strip colors, Bank ◄/► switches layers, and the 9th Master fader controls Master LR (or the active sends bus).'
    : 'Supports USB or RTP-MIDI network (MC mode, SLAVE role).';
  const ports = [...new Set([...s.extenderPorts, ...(s.extenderPort ? [s.extenderPort] : [])])];
  if (!busy($('port'))) redo('port', ports, () => options([['', 'Automatic'], ...ports.map(p => [p, p])]));
  put('port', s.extenderPort);
  $('port').disabled = locked;
  tick('needs-touch', s.needsTouch, s.words.needsTouch, s.words.needsTouchNote);
  $('needs-touch').disabled = locked;
  $('pause-mixer').textContent = s.paused ? s.words.resume : s.words.pause;
  $('pause-mixer').disabled = locked && !s.paused;
  $('pause-note').textContent = s.words.pauseNote;
  showPersonalMix(locked);
  $('version').textContent = `MixingSurface ${s.version}, built ${s.built}`;
  $('error-list').href = s.errorList;
}

// Compact pure-JS QR code SVG generator (byte mode, ECC-L, versions 1–4)
function qrSVG(text) {
  const data = [...new TextEncoder().encode(text)];
  const caps = [0, 17, 32, 53, 78];
  const ver = caps.findIndex((c, i) => i >= 1 && data.length <= c);
  if (ver < 1) return '';
  const size = 17 + ver * 4;
  const totalCW = [0, 26, 44, 70, 100][ver];
  const ecCW = [0, 7, 10, 15, 20][ver];
  const dataCW = totalCW - ecCW;
  const bits = [];
  const push = (v, n) => { for (let i = n - 1; i >= 0; i--) bits.push((v >> i) & 1) };
  push(4, 4); push(data.length, 8);
  for (const b of data) push(b, 8);
  for (let i = 0; i < 4 && bits.length < dataCW * 8; i++) bits.push(0);
  while (bits.length % 8) bits.push(0);
  const bytes = [];
  for (let i = 0; i < bits.length; i += 8) {
    let v = 0; for (let j = 0; j < 8; j++) v = (v << 1) | bits[i + j];
    bytes.push(v);
  }
  const pad = [0xEC, 0x11];
  for (let i = 0; bytes.length < dataCW; i++) bytes.push(pad[i & 1]);
  const exp = new Uint8Array(512), log = new Uint8Array(256);
  for (let i = 0, x = 1; i < 255; i++) { exp[i] = x; log[x] = i; x = (x << 1) ^ (x & 128 ? 0x11D : 0) }
  for (let i = 255; i < 512; i++) exp[i] = exp[i - 255];
  const mul = (a, b) => a && b ? exp[log[a] + log[b]] : 0;
  let gen = [1];
  for (let i = 0; i < ecCW; i++) {
    const next = new Array(gen.length + 1).fill(0);
    for (let j = 0; j < gen.length; j++) { next[j] ^= gen[j]; next[j + 1] ^= mul(gen[j], exp[i]) }
    gen = next;
  }
  const ec = new Array(ecCW).fill(0);
  for (const b of bytes) {
    const f = b ^ ec.shift(); ec.push(0);
    for (let j = 0; j < ecCW; j++) ec[j] ^= mul(gen[j + 1], f);
  }
  const all = [...bytes, ...ec];
  const grid = Array.from({ length: size }, () => new Int8Array(size).fill(-1));
  const res = Array.from({ length: size }, () => new Uint8Array(size));
  const setM = (r, c, v, lock = 1) => { if (r >= 0 && r < size && c >= 0 && c < size) { grid[r][c] = v ? 1 : 0; if (lock) res[r][c] = 1 } };
  const finder = (r0, c0) => {
    for (let r = -1; r <= 7; r++) for (let c = -1; c <= 7; c++) {
      const on = r >= 0 && r <= 6 && c >= 0 && c <= 6 && (r === 0 || r === 6 || c === 0 || c === 6 || (r >= 2 && r <= 4 && c >= 2 && c <= 4));
      setM(r0 + r, c0 + c, on);
    }
  };
  finder(0, 0); finder(0, size - 7); finder(size - 7, 0);
  for (let i = 8; i < size - 8; i++) { setM(6, i, i % 2 === 0); setM(i, 6, i % 2 === 0) }
  if (ver >= 2) {
    const pos = size - 7;
    for (let r = -2; r <= 2; r++) for (let c = -2; c <= 2; c++) {
      setM(pos + r, pos + c, Math.max(Math.abs(r), Math.abs(c)) !== 1);
    }
  }
  setM(size - 8, 8, 1);
  for (let i = 0; i < 9; i++) { if (i !== 6) { res[8][i] = 1; res[i][8] = 1 } }
  for (let i = 0; i < 8; i++) { res[8][size - 1 - i] = 1; res[size - 1 - i][8] = 1 }
  let bi = 0, up = -1;
  for (let col = size - 1; col > 0; col -= 2) {
    if (col === 6) col--;
    for (let step = 0; step < size; step++) {
      const r = up < 0 ? size - 1 - step : step;
      for (const dc of [0, -1]) {
        const c = col + dc;
        if (res[r][c]) continue;
        const bit = bi < all.length * 8 ? (all[bi >> 3] >> (7 - (bi & 7))) & 1 : 0;
        bi++;
        setM(r, c, bit ^ ((r + c) % 2 === 0 ? 1 : 0), 0);
      }
    }
    up = -up;
  }
  // Format info for ECC-L (01) + mask 0 (000) -> precomputed BCH 0x77C4
  const fmt = 0x77C4;
  for (let i = 0; i < 15; i++) {
    const b = (fmt >> i) & 1;
    if (i < 6) setM(8, i, b); else if (i < 8) setM(8, i + 1, b); else setM(14 - i, 8, b);
    if (i < 8) setM(size - 1 - i, 8, b); else setM(8, size - 15 + i, b);
  }
  const ns = 'http' + '://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', `-2 -2 ${size + 4} ${size + 4}`);
  svg.setAttribute('shape-rendering', 'crispEdges');
  let d = '';
  for (let r = 0; r < size; r++) for (let c = 0; c < size; c++) if (grid[r][c] === 1) d += `M${c},${r}h1v1h-1z`;
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', d); path.setAttribute('fill', '#000');
  svg.append(path);
  return svg;
}

function showPersonalMix(locked) {
  const p = s.personalMix;
  if (!p) return;
  $('pmix-enabled').checked = p.enabled; $('pmix-enabled').disabled = locked;
  const note = !p.isDMix ? 'Available when Format is Violet Audio dMix 128.'
    : !p.enabled ? 'Turned off — band phones cannot adjust mixes.'
    : (p.online ? 'Live on dMix 128' : 'Waiting for dMix 128') + ` · ${p.activePhones} phone${p.activePhones === 1 ? '' : 's'} active`;
  $('pmix-status').textContent = note;
  $('pmix-share').hidden = !p.enabled;
  redo('pmix-urls', p.lanURLs, () => p.lanURLs.map(u => el('a', { href: u, target: '_blank', rel: 'noreferrer' }, u)));
  if (drawn.get('pmix-qr') !== p.primaryURL) {
    drawn.set('pmix-qr', p.primaryURL);
    const svg = qrSVG(p.primaryURL);
    if (svg) $('pmix-qr').replaceChildren(svg);
  }
  put('pmix-maxdb', String(Math.round(p.maxLevelDB))); $('pmix-maxdb').disabled = locked;
  for (const [id, key] of [['pmix-master', 'allowMaster'], ['pmix-pan', 'allowPan'], ['pmix-mute', 'allowMute'], ['pmix-sub', 'includeSubgroups'], ['pmix-fxr', 'includeFXReturns']]) {
    $(id).checked = !!p[key]; $(id).disabled = locked;
  }
  put('pmix-chmode', p.channelMode); $('pmix-chmode').disabled = locked;
  $('pmix-eng-pin').textContent = p.hasEngineerPin ? 'Change Engineer PIN…' : 'Set Engineer PIN…';
  $('pmix-eng-pin').disabled = locked;
  $('pmix-eng-clear').hidden = !p.hasEngineerPin;
  $('pmix-eng-clear').disabled = locked;
  redo('pmix-auxes', [p.auxes, locked], () => p.auxes.map(a => {
    const cb = el('input', { type: 'checkbox', checked: a.enabled, disabled: locked, onchange: e => ask({ what: 'pmixAux', number: a.index, on: e.target.checked }) });
    const inp = el('input', { type: 'text', value: a.customName, maxLength: 40, disabled: locked, placeholder: a.mixerName || (a.stereo ? `Aux ${a.number}–${a.pairNumber}` : `Aux ${a.number}`),
      onchange: e => ask({ what: 'pmixAux', number: a.index, name: e.target.value }) });
    const pinBtn = el('button', { type: 'button', disabled: locked, onclick: () => {
      const v = window.prompt(a.hasPin ? `New PIN for ${a.label} (leave blank to clear):` : `Set PIN for ${a.label}:`);
      if (v === null) return;
      ask({ what: 'pmixAux', number: a.index, text: v });
    } }, a.hasPin ? 'PIN ✓' : 'PIN');
    return el('div', { className: 'pmix-aux-row' }, cb, el('div', { className: 'name-col' }, el('small', {}, a.stereo ? `Aux ${a.number}–${a.pairNumber} Stereo` : `Aux ${a.number} Mono`), inp), pinBtn);
  }));
}

function found() {
  const mine = s.found.filter(f => f.mixer === s.mixer), others = s.found.filter(f => f.mixer !== s.mixer);
  const label = m => m === 'cq' ? 'CQ' : m === 'dmix' ? 'dMix 128' : 'SQ';
  const rows = mine.map(f => el('button', { type: 'button', 'aria-pressed': f.address === s.address, disabled: !!s.showLocked, onclick: () => use(f.address, f.name) },
    el('span', {}, f.name), el('span', {}, f.address)));
  if (s.searchProblem) rows.push(problem(s.searchProblem));
  else if (!s.searching && searched && !mine.length) rows.push(el('p', { className: 'note' }, `No ${s.mixerName} found on this network.`));
  if (others.length) {
    const names = [...new Set(others.map(f => label(f.mixer)))].join(' / ');
    rows.push(el('p', { className: 'note' }, `${others.length === 1 ? 'A ' + names : others.length + ' ' + names + ' mixers'} also found: choose ${names} above.`));
  }
  return rows;
}
let searched = false;

function strips() {
  return Array.from({ length: 8 }, (_, i) => {
    const c = channel(at(layer, i)), bus = s.busNames.find(b => b.id === s.buses[i]);
    const tile = el('b', { className: 'c' + (c ? colourOf(c) : 0) }, c ? nameOf(c).slice(0, 7) : '');
    return el('button', { type: 'button', disabled: !!s.showLocked, 'aria-label': `Strip ${i + 1}: ${c ? nameOf(c) : 'nothing'}`, onclick: () => edit(i) },
      el('small', {}, i + 1 + (s.keepLR && i === 7 ? ' locked' : '')), tile, el('small', {}, c ? c.name : 'Nothing'), el('small', {}, bus ? 'Sends: ' + bus.name : 'No sends'));
  });
}

// Saved configurations

function configurations() {
  if (!s.configurations.length) return [el('p', { className: 'note' }, 'Nothing saved yet. Set everything up the way you like it, then save it under a name.')];
  return s.configurations.map(c => el('button', { type: 'button', 'aria-pressed': c.current, onclick: () => pick(c) },
    el('span', {}, c.name + (c.changed ? ' (changed since)' : '')), el('span', {}, c.mixer ? [c.mixer, c.address].filter(Boolean).join(', ') : 'Can’t be read')));
}
let fileMode = 'all', partsTarget = null, activeConfigName = null;
async function pick(c) {
  leave();
  activeConfigName = c.name;
  const locked = !!s.showLocked;
  const href = '/configurations/' + encodeURIComponent(c.name);
  $('cfg-h').textContent = c.name;
  $('cfg-text').textContent = locked
    ? 'Show Lock is on. Unlock Show Lock to load or delete a configuration.'
    : c.leaves
      ? `Loading all of it makes the Extender stop controlling the ${s.mixerName} at ${s.address} and connect to ${c.address || 'nothing yet'} instead. The ${s.mixerName}’s mix stays as it is.`
      : 'Loading replaces what’s set now. Anything you haven’t saved is kept as “Before last load”.';
  $('cfg-load').disabled = locked;
  $('cfg-parts').hidden = !c.mixer;
  $('cfg-parts').disabled = locked;
  $('cfg-delete').disabled = locked;
  $('cfg-export').href = href;
  $('cfg-export').download = c.name + '.json';
  $('cfg-export').onclick = () => setTimeout(() => { if ($('cfg-actions').open && activeConfigName === c.name) $('cfg-actions').close('export') }, 0);
  $('cfg-share').hidden = true;
  $('cfg-share').onclick = null;
  $('cfg-load').onclick = () => { $('cfg-actions').close('load'); ask({ what: 'loadConfiguration', name: c.name }) };
  $('cfg-parts').onclick = () => { $('cfg-actions').close('parts'); openPartsDialog({ kind: 'saved', config: c }) };
  $('cfg-delete').onclick = async () => {
    $('cfg-actions').close('delete');
    if (await choose(`Delete “${c.name}”?`, 'The saved copy is deleted for good. What’s set now stays as it is.', ['Delete']) === 0) {
      ask({ what: 'removeConfiguration', name: c.name });
    }
  };
  $('cfg-actions').returnValue = '';
  $('cfg-actions').showModal();
  if (c.mixer && typeof navigator.share === 'function' && typeof navigator.canShare === 'function' && typeof File === 'function') {
    try {
      const r = await fetch(href);
      if (!r.ok || !$('cfg-actions').open || activeConfigName !== c.name) return;
      const text = await r.text();
      if (!$('cfg-actions').open || activeConfigName !== c.name) return;
      const file = new File([text], c.name + '.json', { type: 'application/json' });
      if (navigator.canShare({ files: [file] })) {
        $('cfg-share').hidden = false;
        $('cfg-share').onclick = async () => {
          try { await navigator.share({ files: [file], title: c.name }) }
          catch (err) { if (err?.name !== 'AbortError') $('cfg-actions').close('share') }
        };
      }
    } catch { }
  }
}
function updatePartsGo() {
  $('parts-go').disabled = !$('parts-list').querySelector('input:checked');
}
function openPartsDialog(target) {
  partsTarget = target;
  const title = target.kind === 'saved' ? target.config.name : target.name;
  const srcMixer = target.kind === 'saved' ? target.config.mixer : target.mixer;
  const sameMixer = !srcMixer || srcMixer.toLowerCase() === s.mixer.toLowerCase();
  $('parts-h').textContent = `Load parts of “${title}”`;
  $('parts-note').textContent = 'Choose what to bring in. Everything else stays as it is now. Unsaved changes are kept as “Before last load”. '
    + (sameMixer
      ? `Applies to your ${s.mixerName} setup.`
      : `Saved for ${srcMixer}. Without Mixer & connection, its ${s.mixerName} settings are loaded into your current ${s.mixerName} setup.`);
  const list = s.configurationParts || [];
  $('parts-list').replaceChildren(...list.map(p => {
    const box = el('input', { type: 'checkbox', value: p.id, onchange: updatePartsGo });
    return el('label', { className: 'part-row' }, box, el('span', {}, el('strong', {}, p.title), el('small', {}, p.summary)));
  }));
  $('parts-go').disabled = true;
  $('load-parts').returnValue = '';
  $('load-parts').showModal();
}
$('parts-all').onclick = () => { for (const b of $('parts-list').querySelectorAll('input')) b.checked = true; updatePartsGo() };
$('parts-none').onclick = () => { for (const b of $('parts-list').querySelectorAll('input')) b.checked = false; updatePartsGo() };
$('load-parts').onclose = async () => {
  const target = partsTarget;
  partsTarget = null;
  if (!target || $('load-parts').returnValue !== 'load') return;
  const parts = [...$('parts-list').querySelectorAll('input:checked')].map(b => b.value);
  if (!parts.length) return;
  const switches = parts.includes('connection');
  if (target.kind === 'saved') {
    const c = target.config;
    if (switches && c.leaves && await choose(`Load parts of “${c.name}”?`,
      `The Extender stops controlling the ${s.mixerName} at ${s.address} and connects to ${c.address || 'nothing yet'} instead. The ${s.mixerName}’s mix stays as it is.`,
      ['Load']) !== 0) return;
    ask({ what: 'loadConfiguration', name: c.name, parts });
  } else {
    if (switches && s.online && await choose('Load parts from this file?',
      `Including Mixer & connection can move the Extender to another mixer. The ${s.mixerName}’s mix stays as it is.`,
      ['Load']) !== 0) return;
    ask({ what: 'openConfiguration', name: target.name, text: target.text, parts });
  }
};
$('save').onclick = () => {
  leave();
  $('save-name').value = s.configurations.find(c => c.current)?.name || '';
  $('save-as').returnValue = '';
  $('save-as').showModal();
};
$('save-as').onclose = async () => {
  const name = $('save-name').value.trim();
  if ($('save-as').returnValue !== 'save' || !name) return;
  if (s.configurations.some(c => c.name.toLowerCase() === name.toLowerCase())
    && await choose(`Replace “${name}”?`, 'What was saved under that name is replaced with what’s set now.', ['Replace']) !== 0) return;
  ask({ what: 'saveConfiguration', name });
};
$('open').onclick = () => { leave(); fileMode = 'all'; $('file').click() };
$('open-parts').onclick = () => { leave(); fileMode = 'parts'; $('file').click() };
$('file').onchange = async () => {
  const f = $('file').files[0];
  $('file').value = '';
  if (!f) return;
  const mode = fileMode, name = f.name.replace(/\.json$/i, '');
  let text = '', parsed = null;                 // the Raspberry Pi says what's wrong with a file that can't be used
  try { if (f.size < 200000) { parsed = JSON.parse(await f.text()); text = JSON.stringify(parsed) } } catch { }
  if (mode === 'parts') {
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      ask({ what: 'openConfiguration', name, text, parts: ['layers'] });
      return;
    }
    const mixer = parsed.mixer === 'cq' ? 'CQ' : parsed.mixer === 'dmix' ? 'dMix 128' : parsed.mixer === 'sq' ? 'SQ' : '';
    openPartsDialog({ kind: 'file', name, text, mixer });
    return;
  }
  if (s.online && await choose('Load this file?', `It replaces what’s set now, and can move the Extender to another mixer. The ${s.mixerName}’s mix stays as it is.`, ['Load']) !== 0) return;
  ask({ what: 'openConfiguration', name, text });
};

// Changing a strip

function edit(i) {
  const locked = s.keepLR && i === 7, l = layer;
  editing = { i, l, mixer: s.mixer };
  $('strip-h').textContent = `Strip ${i + 1}, layer ${s.followsMixer ? s.layerTitles[l] : l + 1}`;
  $('strip-locked').hidden = !locked;
  $('strip-channel-row').hidden = locked || s.followsMixer;
  $('strip-channel').replaceChildren(...options([['', 'Nothing'], ...s.channels.map(c => [c.id, c.mixerName && c.mixerName !== c.name ? `${c.name} (${c.mixerName})` : c.name])]));
  $('strip-channel').value = at(l, i);
  $('strip-bus').replaceChildren(...options([['', 'Nothing'], ...s.busNames.map(b => [b.id, 'Sends to ' + b.name])]));
  $('strip-bus').value = s.buses[i];
  belongs();
  $('strip').returnValue = '';
  $('strip').showModal();
}
/// The name and colour belong to the channel, so another channel brings its own.
function belongs() {
  const c = channel(editing.i === 7 && s.keepLR ? 'lr' : $('strip-channel').value), label = c && s.labels[c.id];
  $('strip-name').value = label?.name || '';
  $('strip-name').placeholder = c ? c.mixerName || c.name : '';
  $('strip-name').disabled = $('strip-colours').disabled = !c;
  const auto = c?.mixerColour != null ? `Automatic (${s.colours[c.mixerColour]})` : 'Automatic';
  $('strip-colours').querySelector('div').replaceChildren(...[auto, ...s.colours].map((name, n) =>
    el('label', { className: n ? 'c' + (n - 1) : 'auto' }, el('input', { type: 'radio', name: 'colour', value: n ? String(n - 1) : '', checked: n ? label?.colour === n - 1 : label?.colour == null }), name)));
}
$('strip-channel').onchange = belongs;
$('strip').onclose = () => {
  const { i, l, mixer } = editing;
  if ($('strip').returnValue !== 'save') return;
  const locked = $('strip-channel-row').hidden, colour = $('strip-colours').querySelector(':checked')?.value;
  const change = { what: 'strip', mixer, layer: l, strip: i, bus: $('strip-bus').value };
  if (!locked) change.channel = $('strip-channel').value;
  if (!$('strip-name').disabled) { change.name = $('strip-name').value; if (colour) change.colour = Number(colour) }
  ask(change);
};
// Return in a text field should save, not press the first button, which is Cancel.
for (const d of ['strip', 'save-as']) $(d).querySelector('form').onkeydown = e => {
  if (e.key === 'Enter' && e.target.matches('input')) { e.preventDefault(); $(d).close('save') }
};

// A question with buttons. Gives the number of the button, or -1 for none.

function choose(title, text, buttons) {
  $('ask-h').textContent = title;
  $('ask-text').textContent = text;
  $('ask-buttons').replaceChildren(el('button', { value: '-1' }, 'Cancel'), ...buttons.map((b, i) => el('button', { value: String(i), className: i ? '' : 'main' }, b)));
  $('ask').returnValue = '-1';
  $('ask').showModal();
  return new Promise(done => { $('ask').onclose = () => done(Number($('ask').returnValue || -1)) });
}

// The controls

const lastProfileByMake = {};
async function pickMake(mk) {
  leave();
  if (!mk || mk.id === s.make) return;
  const preferred = lastProfileByMake[mk.id];
  const target = mk.profiles.some(p => p.id === preferred) ? preferred : (mk.profiles[0]?.id || '');
  if (target) await pickProfile(target);
}
async function pickProfile(m) {
  leave();
  if (m === s.format) return;
  const kind = m === 'cq' ? 'cq' : m === 'dmix' ? 'dmix' : 'sq';
  const label = kind === 'dmix' ? 'dMix 128' : kind.toUpperCase();
  if (kind !== s.mixer) {
    if (s.online && await choose(`Switch to ${label}?`, `The Extender stops controlling the ${s.mixerName} now. The ${s.mixerName}'s mix stays as it is.`, ['Switch']) !== 0) return;
    layer = 0;
  }
  await ask({ what: 'mixer', text: m });
}
async function use(address, name) {
  const moving = address !== s.address;
  if (moving && s.online && await choose('Change mixer?', `The Extender stops controlling ${s.address} now, and controls ${name || address} instead.`, ['Change']) !== 0) { $('address').value = s.address; return }
  await set('address', { text: address });
}
$('connect').onclick = () => { $('address').blur(); use($('address').value.trim()) };
$('address').onkeydown = e => { if (e.key === 'Enter') $('connect').click() };
$('find').onclick = () => { searched = true; ask({ what: 'find' }) };
$('midi').onchange = e => { e.target.blur(); set('midiChannel', { number: Number(e.target.value) }) };
$('law').onchange = e => { e.target.blur(); set('faderLaw', { text: e.target.value }) };
$('surface-model').onchange = e => { e.target.blur(); ask({ what: 'surfaceModel', text: e.target.value }) };
$('port').onchange = e => { e.target.blur(); set('extenderPort', { text: e.target.value }) };
$('layer-name').onkeydown = e => { if (e.key === 'Enter') e.target.blur() };
$('layer-name').onchange = e => set('layerName', { layer, text: e.target.value });
$('names').onchange = e => set('readsNames', { on: e.target.checked });
$('needs-touch').onchange = e => set('needsTouch', { on: e.target.checked });
$('meters').onchange = e => set('showsMeters', { on: e.target.checked });
$('soft-keys').onchange = e => set('softKeys', { on: e.target.checked });
$('keep-lr').onchange = async e => {
  const on = e.target.checked;
  let number = 1;
  if (s.followsMixer) number = 0;                // the layers it would deal out again aren't in use
  else if (!s.standardLayers) {
    const n = await choose(on ? 'Switch to banks of 7 with Master LR on strip 8?' : 'Switch to banks of 8?',
      'You have changed some layers. Deal all 8 out again in the standard way, or keep them as they are? Names, colours and sends buses stay either way.',
      ['Keep my layers', on ? 'Use banks of 7' : 'Use banks of 8']);
    if (n < 0) { $('keep-lr').checked = s.keepLR; return }
    number = n;
  }
  set('keepLR', { on, number });
};
$('follow').onchange = e => set('follow', { on: e.target.checked });
$('steal').onclick = async () => {
  if (s.steal && await choose("Steal the SQ's layers?", s.steal, ['Steal layers']) === 0) set('steal');
};
$('restore').onclick = async () => {
  if (await choose('Restore the standard layers?', `All 8 layers (in banks of ${s.keepLR ? 7 : 8}) and the sends buses go back to how they started. Channel names, colours, buttons and knobs and channel pages are kept.`, ['Restore']) === 0) set('restore');
};
$('standard-jobs').onclick = () => set('standardJobs');
$('page-set').onchange = e => { const v = e.target.value; e.target.blur(); pageSet = v; pageN = 0; show() };
$('page-n').onchange = e => { const v = Number(e.target.value); e.target.blur(); pageN = v; show() };
$('page-name').onkeydown = e => { if (e.key === 'Enter') e.target.blur() };
$('page-name').onchange = e => setPage('pageName', { name: e.target.value });
$('page-add').onclick = () => { leave(); setPage('pageAdd'); pageN++ };
$('page-remove').onclick = () => { leave(); setPage('pageRemove') };
$('standard-pages').onclick = () => { leave(); setPage('standardPages') };
$('show-lock').onchange = e => ask({ what: 'showLock', on: e.target.checked });
$('pause-mixer').onclick = () => ask({ what: 'pauseMixer', on: !s.paused });
$('pmix-enabled').onchange = e => ask({ what: 'pmixEnabled', on: e.target.checked });
$('pmix-maxdb').onchange = e => ask({ what: 'pmixMaxDB', number: Number(e.target.value) });
for (const [id, key] of [['pmix-master', 'allowMaster'], ['pmix-pan', 'allowPan'], ['pmix-mute', 'allowMute'], ['pmix-sub', 'includeSubgroups'], ['pmix-fxr', 'includeFXReturns']]) {
  $(id).onchange = e => ask({ what: 'pmixOption', text: key, on: e.target.checked });
}
$('pmix-chmode').onchange = e => ask({ what: 'pmixChannelMode', text: e.target.value });
$('pmix-eng-pin').onclick = () => {
  const v = window.prompt('Set Engineer PIN (protects this settings page; band phones still access /mix):');
  if (v === null || !v.trim()) return;
  ask({ what: 'pmixEngineerPin', text: v.trim() });
};
$('pmix-eng-clear').onclick = () => ask({ what: 'pmixEngineerPin', text: '' });
$('reconnect').onclick = () => ask({ what: 'reconnect' });
$('resend').onclick = () => ask({ what: 'resend' });

// Live monitor

function filterMonitor(events) {
  const src = $('mon-source').value, dir = $('mon-dir').value, q = $('mon-search').value.trim().toLowerCase();
  return events.filter(e => (!src || e.source === src) && (!dir || e.direction === dir)
    && (!q || e.text.toLowerCase().includes(q) || (e.raw && e.raw.toLowerCase().includes(q)) || e.source.toLowerCase().includes(q)));
}
const dirLabel = d => d === 'tx' ? 'TX' : d === 'rx' ? 'RX' : '•';
const srcLabel = x => x ? x[0].toUpperCase() + x.slice(1) : '';
function drawMonitor() {
  if (!monData) return;
  const list = $('mon-list'), near = list.scrollHeight - list.scrollTop - list.clientHeight < 36;
  const rows = filterMonitor(monData.events);
  const stats = [monData.lastActivity, `${monData.rate} msg/s`, monData.scene ? `Scene ${monData.scene}` : ''].filter(Boolean).join(' · ');
  $('mon-stats').textContent = stats || '0 msg/s';
  list.replaceChildren(...(rows.length ? rows.map(e => el('button', {
    type: 'button', className: e.advanced ? 'adv' : '', 'aria-selected': String(e.id === monSelected),
    onclick: () => { monSelected = e.id; drawMonitor() }
  },
    el('span', { className: 'src' }, e.time),
    el('span', { className: 'd-' + e.direction }, dirLabel(e.direction)),
    el('span', { className: 'src' }, srcLabel(e.source)),
    el('span', { className: 'msg' }, e.text)))
    : [el('p', { className: 'note' }, 'No matching events yet.')]));
  if (near) list.scrollTop = list.scrollHeight;
  const picked = rows.find(e => e.id === monSelected);
  $('mon-raw').textContent = picked
    ? `${picked.time} ${dirLabel(picked.direction)} ${srcLabel(picked.source)}: ${picked.text}\nRaw: ${picked.raw || '(no wire bytes)'}`
    : 'Tap an event to inspect raw bytes.';
}
async function readMonitor() {
  clearTimeout(monTimer);
  if (!$('monitor-box').open || monPaused) return;
  try {
    const r = await fetch(monAdvanced ? '/monitor/all' : '/monitor', { headers: apiHeaders() });
    if (r.ok) { monData = await r.json(); drawMonitor() }
  } catch { }
  if ($('monitor-box').open && !monPaused && !document.hidden) monTimer = setTimeout(readMonitor, 1000);
}
$('monitor-box').ontoggle = () => { clearTimeout(monTimer); if ($('monitor-box').open && !monPaused) readMonitor() };
$('mon-simple').onclick = () => { monAdvanced = false; $('mon-simple').setAttribute('aria-pressed', 'true'); $('mon-advanced').setAttribute('aria-pressed', 'false'); readMonitor() };
$('mon-advanced').onclick = () => { monAdvanced = true; $('mon-simple').setAttribute('aria-pressed', 'false'); $('mon-advanced').setAttribute('aria-pressed', 'true'); readMonitor() };
$('mon-source').onchange = drawMonitor;
$('mon-dir').onchange = drawMonitor;
$('mon-search').oninput = drawMonitor;
$('mon-pause').onclick = () => { monPaused = !monPaused; $('mon-pause').textContent = monPaused ? 'Resume' : 'Pause'; if (!monPaused) readMonitor() };
$('mon-clear').onclick = async () => { monSelected = null; await ask({ what: 'clearMonitor' }); readMonitor() };
$('mon-copy').onclick = e => {
  const rows = monData ? filterMonitor(monData.events) : [];
  const text = rows.map(r => `${r.time}  ${dirLabel(r.direction).padEnd(2)}  ${srcLabel(r.source).padEnd(8)}  ${r.text}${r.raw ? '  [' + r.raw + ']' : ''}`).join('\n');
  copy(text, e.currentTarget);
};

async function readLog() {
  try { const r = await fetch('/log', { headers: apiHeaders() }); if (r.ok) { $('log').textContent = await r.text(); $('log').scrollTop = $('log').scrollHeight } } catch { }
}
$('log-box').ontoggle = () => { if ($('log-box').open) readLog() };
$('copy-log').onclick = e => copy($('log').textContent, e.currentTarget);
ask();
"""#

static let icon = #"""
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#1c1f23"/><g fill="#3a3f47"><rect x="15" y="10" width="4" height="44" rx="2"/><rect x="30" y="10" width="4" height="44" rx="2"/><rect x="45" y="10" width="4" height="44" rx="2"/></g><rect x="9" y="30" width="16" height="9" rx="3" fill="#7cc7ff"/><rect x="24" y="17" width="16" height="9" rx="3" fill="#f1f3f5"/><rect x="39" y="38" width="16" height="9" rx="3" fill="#ff5a4f"/></svg>
"""#
}
