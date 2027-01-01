import Foundation

/// Self-contained mobile-first SQ4U-style Personal Mix web page served at `/mix`.
/// Zero external requests, zero inline scripts or inline styles (strict CSP).
enum PersonalMixPage {
    static let awakeMP4: [UInt8] = {
        let b64 = "AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAMVbW9vdgAAAGxtdmhkAAAAAAAAAAAAAAAAAAAD6AAAB9AAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAkB0cmFrAAAAXHRraGQAAAADAAAAAAAAAAAAAAABAAAAAAAAB9AAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAABAAAAAABAAAAAQAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAfQAAAAAAABAAAAAAG4bWRpYQAAACBtZGhkAAAAAAAAAAAAAAAAAABAAAAAgABVxAAAAAAALWhkbHIAAAAAAAAAAHZpZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABY21pbmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAASNzdGJsAAAAt3N0c2QAAAAAAAAAAQAAAKdhdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAABAAEABIAAAASAAAAAAAAAABFExhdmM2My4xLjEwMSBsaWJ4MjY0AAAAAAAAAAAAAAAAGP//AAAALWF2Y0MBQsAe/+EAFWdCwB7d7ARAAAADAEAAAAMAg8WL4AEABWjODyyAAAAAEHBhc3AAAAABAAAAAQAAABRidHJ0AAAAAAAACgwAAAAAAAAAGHN0dHMAAAAAAAAAAQAAAAIAAEAAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAACAAAAAQAAABxzdHN6AAAAAAAAAAAAAAACAAACcQAAABIAAAAUc3RjbwAAAAAAAAABAAADRQAAAGF1ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRhAAAAAQAAAABMYXZmNjMuMS4xMDEAAAAIZnJlZQAAAottZGF0AAACXgYF//9a3EXpvebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NSByMzIyMiBiMzU2MDVhIC0gSC4yNjQvTVBFRy00IEFWQyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyNSAtIGh0dHA6Ly93d3cudmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTAgcmVmPTEgZGVibG9jaz0xOjA6MCBhbmFseXNlPTB4MToweDExMSBtZT1oZXggc3VibWU9NyBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG1peGVkX3JlZj0wIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9MSA4eDhkY3Q9MCBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0X3Bza2lwPTEgY2hyb21hX3FwX29mZnNldD0tMiB0aHJlYWRzPTEgbG9va2FoZWFkX3RocmVhZHM9MSBzbGljZWRfdGhyZWFkcz0wIG5yPTAgZGVjaW1hdGU9MSBpbnRlcmxhY2VkPTAgYmZyYW1lcz0wIHdlaWdodHA9MCBrZXlpbnQ9MSBrZXlpbnRfbWluPTEgc2NlbmVjdXQ9NDAgaW50cmFfcmVmcmVzaD0wIHJjPWNyZiBtYnRyZWU9MCBjcmY9MjMuMCBxY29tcD0wLjYwIHFwbWluPTAgcXBtYXg9NjkgcXBzdGVwPTQgaXBfcmF0aW89MS40MCBhcT0xOjEuMDAAgAAAAAtliIQEvJigADijgAAAAA5liIIBf///w9FAAFXn4A=="
        return Data(base64Encoded: b64).map { [UInt8]($0) } ?? []
    }()

static let html = #"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#0e1114">
<title>Personal Mix</title>
<link rel="icon" href="/icon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/mix/app.css">
</head>
<body>
<div id="app">
  <section id="pick-screen" class="screen">
    <header class="pick-head">
      <div>
        <h1>Personal Mix</h1>
        <p id="pick-status" class="sub">Connecting…</p>
      </div>
      <button id="pick-awake" type="button" class="pill-btn" aria-pressed="false">Awake</button>
    </header>
    <div id="pick-error" class="err-box" hidden></div>
    <p id="pick-notice" class="notice" hidden></p>
    <div id="aux-list" class="aux-grid"></div>
    <footer class="pick-foot">
      <span id="pick-version"></span>
    </footer>
  </section>

  <section id="mix-screen" class="screen" hidden>
    <header class="topbar">
      <div class="tb-left">
        <i id="conn-dot" class="dot" aria-label="Status"></i>
        <div class="tb-titles">
          <strong id="mix-title">Mix</strong>
          <span id="mix-sub" class="sub"></span>
        </div>
      </div>
      <nav class="seg" role="tablist" aria-label="View">
        <button id="tab-groups" type="button" role="tab" aria-selected="true">Groups</button>
        <button id="tab-channels" type="button" role="tab" aria-selected="false">Channels</button>
      </nav>
      <div class="tb-right">
        <button id="awake-btn" type="button" class="pill-btn" aria-pressed="false">Awake</button>
        <button id="back-btn" type="button" class="pill-btn">Mixes</button>
      </div>
    </header>

    <div id="mix-error" class="err-box" hidden></div>

    <div id="groups-view" class="groups-view">
      <div id="groups-scroll" class="groups-scroll"></div>
      <div id="master-pin" class="master-pin" hidden></div>
    </div>

    <div id="channels-view" class="channels-view" hidden>
      <div class="filter-bar">
        <div id="filter-pills" class="pills"></div>
        <button id="edit-groups-btn" type="button" class="pill-btn">Edit Groups</button>
      </div>
      <div id="group-editor" class="group-editor" hidden>
        <div class="ge-row">
          <div id="ge-tabs" class="pills"></div>
          <button id="ge-add" type="button" class="pill-btn">+ Group</button>
        </div>
        <div class="ge-row">
          <input id="ge-name" type="text" maxlength="20" placeholder="Group name" autocomplete="off">
          <div id="ge-colours" class="colour-dots"></div>
          <button id="ge-del" type="button" class="pill-btn danger">Remove</button>
        </div>
        <p class="ge-hint">Tap channels below to add or remove them from this group. Changes save automatically.</p>
      </div>
      <div id="ch-list" class="ch-list"></div>
      <div class="ch-foot">
        <button id="toggle-unnamed" type="button" class="pill-btn" hidden>Show unnamed</button>
        <button id="show-all-btn" type="button" class="pill-btn" hidden></button>
      </div>
    </div>
  </section>

  <dialog id="pin-dialog" aria-labelledby="pin-title">
    <form method="dialog" id="pin-form">
      <h2 id="pin-title">Enter PIN</h2>
      <p id="pin-desc" class="sub"></p>
      <input id="pin-input" type="password" inputmode="numeric" maxlength="12" autocomplete="off" placeholder="PIN">
      <div id="pin-error" class="err-box" hidden></div>
      <div class="dlg-actions">
        <button id="pin-cancel" type="button">Cancel</button>
        <button id="pin-ok" type="submit" class="primary">Unlock</button>
      </div>
    </form>
  </dialog>

  <video id="awake-video" src="/mix/awake.mp4" loop muted playsinline preload="auto" hidden></video>
</div>
<script src="/mix/app.js"></script>
</body>
</html>
"""#

static let css = #"""
:root {
  color-scheme: dark;
  --bg: #0e1114;
  --panel: #161b20;
  --raised: #1f262e;
  --line: #2f3842;
  --ink: #f3f6f9;
  --soft: #9aa5b1;
  --accent: #68bfff;
  --good: #4fe085;
  --bad: #ff6b63;
  --warn: #f5b942;
  --mute-bg: #c93732;
  --c0: #6d7885;
  --c1: #ff5d55;
  --c2: #4bd97c;
  --c3: #f2be42;
  --c4: #569dff;
  --c5: #c278ff;
  --c6: #42d9e8;
  --c7: #e6ebf0;
}
* { box-sizing: border-box; -webkit-tap-highlight-color: transparent }
[hidden] { display: none !important }
html, body {
  margin: 0; padding: 0; height: 100%; width: 100%;
  background: var(--bg); color: var(--ink);
  font: 15px/1.35 -apple-system, system-ui, "Segoe UI", Roboto, sans-serif;
  overflow: hidden;
  user-select: none; -webkit-user-select: none;
}
#app { height: 100%; display: flex; flex-direction: column }
.screen { height: 100%; display: flex; flex-direction: column; padding: env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left) }
button, input { font: inherit; color: inherit }
button { background: var(--raised); border: 1px solid var(--line); border-radius: 10px; padding: 8px 12px; cursor: pointer }
button:active { opacity: .82 }
button.primary { background: #1e6cb0; border-color: #3a8fd6; color: #fff; font-weight: 600 }
button.danger { background: #4a2020; border-color: #7d3232; color: #ffb3ae }
.sub { color: var(--soft); font-size: 13px; margin: 0 }
.pill-btn { padding: 6px 10px; font-size: 13px; border-radius: 999px; white-space: nowrap }
.pill-btn[aria-pressed="true"] { background: #1d4e34; border-color: var(--good); color: #d8ffea }

/* Pick screen */
#pick-screen { overflow-y: auto; padding: max(16px, env(safe-area-inset-top)) max(16px, env(safe-area-inset-right)) max(24px, env(safe-area-inset-bottom)) max(16px, env(safe-area-inset-left)) }
.pick-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; margin-bottom: 16px }
.pick-head h1 { margin: 0 0 4px; font-size: 26px; letter-spacing: -.02em }
.notice { background: #262115; border: 1px solid #6b5322; border-radius: 12px; padding: 12px 14px; color: #ffe3a8; margin-bottom: 14px }
.aux-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(160px, 1fr)); gap: 12px; flex: 1; align-content: start }
.aux-card {
  position: relative; display: flex; flex-direction: column; align-items: flex-start; gap: 6px;
  padding: 16px 14px 16px 18px; text-align: left;
  background: var(--panel); border: 1px solid var(--line); border-radius: 14px; overflow: hidden;
  min-height: 82px;
}
.aux-card::before { content: ""; position: absolute; left: 0; top: 0; bottom: 0; width: 6px; background: var(--stripe, var(--c0)) }
.aux-card strong { font-size: 17px; line-height: 1.2 }
.aux-meta { font-size: 12px; color: var(--soft); display: flex; flex-wrap: wrap; gap: 6px; align-items: center }
.badge { background: #25303b; border: 1px solid #3c4b59; border-radius: 6px; padding: 1px 6px; font-size: 11px; color: #cfe6ff }
.badge.lock { background: #332717; border-color: #6b4e24; color: #ffd991 }
.pick-foot { margin-top: 20px; text-align: center; color: var(--soft); font-size: 12px }

/* Top bar */
.topbar {
  display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap;
  padding: 8px 12px; background: var(--panel); border-bottom: 1px solid var(--line); flex-shrink: 0;
}
.tb-left { display: flex; align-items: center; gap: 8px; min-width: 0 }
.tb-titles { display: flex; flex-direction: column; min-width: 0 }
.tb-titles strong { font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis }
.tb-titles .sub { font-size: 11px; white-space: nowrap }
.dot { width: 10px; height: 10px; border-radius: 50%; background: var(--bad); flex-shrink: 0 }
.dot.on { background: var(--good) }
.seg { display: flex; background: var(--bg); border: 1px solid var(--line); border-radius: 10px; padding: 2px }
.seg button { border: none; background: transparent; border-radius: 8px; padding: 6px 12px; font-size: 13px; font-weight: 600; color: var(--soft) }
.seg button[aria-selected="true"] { background: #27323d; color: var(--ink) }
.tb-right { display: flex; align-items: center; gap: 6px }

/* Error banner */
.err-box {
  background: #301718; border: 1px solid #8a3434; border-radius: 10px;
  padding: 10px 12px; margin: 8px 12px 0; color: #ffd3d0; font-size: 13px;
  display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px;
}
.err-box a { color: #9ad1ff }
.err-actions { display: flex; gap: 6px; align-items: center }

/* Groups view (SQ4U) */
.groups-view { flex: 1; display: flex; min-height: 0; overflow: hidden; padding: 10px 8px 12px; gap: 8px }
.groups-scroll { flex: 1; display: flex; gap: 8px; overflow-x: auto; overflow-y: hidden; min-width: 0; align-items: stretch; padding-bottom: 2px }
.master-pin { flex-shrink: 0; display: flex; border-left: 1px solid var(--line); padding-left: 8px }
.g-strip {
  flex: 1 0 82px; min-width: 78px; max-width: 190px; display: flex; flex-direction: column;
  background: var(--panel); border: 1px solid var(--line); border-radius: 14px; padding: 8px 6px; gap: 8px;
}
.g-strip.master { flex: 0 0 86px; width: 86px; border-color: #3c4d5e; background: #141b22 }
.g-head {
  display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px;
  padding: 6px 4px; border-radius: 10px; background: var(--raised); border: none;
  border-top: 4px solid var(--stripe, var(--c0)); text-align: center; min-height: 46px; width: 100%;
}
.g-head strong { font-size: 14px; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap }
.g-head span { font-size: 11px; color: var(--soft) }
.g-head.static { cursor: default }
.vfader {
  position: relative; flex: 1; min-height: 150px; display: flex; align-items: stretch; justify-content: center;
  touch-action: none; cursor: ns-resize; padding: 12px 0;
}
.vf-rail {
  position: relative; width: 12px; height: 100%; border-radius: 999px; background: #0a0d10;
  border: 1px solid #2b343e; overflow: hidden;
}
.vf-fill { position: absolute; left: 0; right: 0; bottom: 0; background: var(--stripe, var(--accent)); opacity: .6 }
.vf-meter { position: absolute; left: -12px; width: 6px; top: 12px; bottom: 12px; background: #0b0e11; border-radius: 3px; overflow: hidden }
.vf-meter-fill { position: absolute; left: 0; right: 0; bottom: 0; background: linear-gradient(to top, #39d16e 0%, #f2c641 78%, #ff5a52 100%); height: 0% }
.vf-cap { position: absolute; left: 10%; right: 10%; height: 2px; background: rgba(255, 92, 92, .75); pointer-events: none }
.vf-cap::after { content: "MAX"; position: absolute; right: 0; top: -13px; font-size: 9px; font-weight: 700; color: #ff8f85; letter-spacing: .04em }
.vf-thumb {
  position: absolute; left: 50%; transform: translate(-50%, 50%);
  width: 52px; height: 30px; border-radius: 8px;
  background: linear-gradient(to bottom, #e6ebf0, #b8c2cc);
  border: 1px solid #59636e; box-shadow: 0 3px 10px rgba(0, 0, 0, .55);
  display: flex; align-items: center; justify-content: center; pointer-events: none;
}
.vf-thumb::before { content: ""; width: 28px; height: 2px; background: #1e242b; border-radius: 2px }
.g-strip.master .vf-thumb { background: linear-gradient(to bottom, #9ad1ff, #549ee0); border-color: #2f699e }
.g-db { text-align: center; font-size: 12px; color: var(--soft); font-variant-numeric: tabular-nums; min-height: 16px }
.mute-btn {
  width: 100%; min-height: 40px; font-size: 12px; font-weight: 700; letter-spacing: .05em;
  background: var(--raised); border: 1px solid var(--line); color: var(--soft); border-radius: 10px;
}
.mute-btn.on { background: var(--mute-bg); border-color: #ff7a70; color: #fff }

/* Channels view */
.channels-view { flex: 1; display: flex; flex-direction: column; min-height: 0; overflow: hidden }
.filter-bar { display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 8px 12px; border-bottom: 1px solid var(--line); flex-shrink: 0 }
.pills { display: flex; gap: 6px; overflow-x: auto; padding-bottom: 2px; flex: 1; min-width: 0 }
.pill {
  padding: 6px 12px; border-radius: 999px; font-size: 13px; font-weight: 600; white-space: nowrap;
  background: var(--panel); border: 1px solid var(--line); color: var(--soft);
}
.pill[aria-pressed="true"] { background: #22384c; border-color: var(--accent); color: #fff }
.group-editor { padding: 10px 12px; background: #141a20; border-bottom: 1px solid var(--line); display: flex; flex-direction: column; gap: 8px; flex-shrink: 0 }
.ge-row { display: flex; align-items: center; gap: 8px; flex-wrap: wrap }
.ge-row input { flex: 1; min-width: 130px; background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 7px 10px }
.colour-dots { display: flex; gap: 6px; align-items: center }
.cdot { width: 24px; height: 24px; border-radius: 50%; border: 2px solid transparent; padding: 0 }
.cdot[aria-pressed="true"] { border-color: #fff; transform: scale(1.1) }
.ge-hint { margin: 0; font-size: 12px; color: var(--soft) }

.ch-list { flex: 1; overflow-y: auto; padding: 8px 12px 16px; display: flex; flex-direction: column; gap: 8px }
.ch-row {
  position: relative; display: flex; flex-direction: column; gap: 6px;
  padding: 10px 12px 10px 16px; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; overflow: hidden;
}
.ch-row::before { content: ""; position: absolute; left: 0; top: 0; bottom: 0; width: 5px; background: var(--stripe, var(--c0)) }
.ch-row.editing { cursor: pointer }
.ch-row.member { border-color: var(--accent); background: #16222e }
.ch-top { display: flex; align-items: center; justify-content: space-between; gap: 8px }
.ch-title { display: flex; align-items: baseline; gap: 8px; min-width: 0 }
.ch-title strong { font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis }
.ch-title span { font-size: 11px; color: var(--soft); white-space: nowrap }
.ch-controls { display: flex; align-items: center; gap: 8px }
.ch-db { font-size: 12px; color: var(--soft); font-variant-numeric: tabular-nums; min-width: 52px; text-align: right }
.ch-mute { min-width: 54px; min-height: 34px; padding: 4px 8px; font-size: 11px; font-weight: 700 }
.ch-mute.on { background: var(--mute-bg); border-color: #ff7a70; color: #fff }
.hfader {
  position: relative; height: 34px; display: flex; align-items: center; touch-action: none; cursor: ew-resize;
}
.hf-rail { position: relative; width: 100%; height: 10px; border-radius: 999px; background: #0a0d10; border: 1px solid #2b343e; overflow: hidden }
.hf-meter { position: absolute; left: 0; top: 0; bottom: 0; width: 0%; background: linear-gradient(to right, #39d16e 0%, #f2c641 78%, #ff5a52 100%); opacity: .5 }
.hf-fill { position: absolute; left: 0; top: 0; bottom: 0; background: var(--stripe, var(--accent)); opacity: .65 }
.hf-cap { position: absolute; top: 4px; bottom: 4px; width: 2px; background: rgba(255, 92, 92, .8); pointer-events: none }
.hf-thumb {
  position: absolute; top: 50%; transform: translate(-50%, -50%);
  width: 28px; height: 28px; border-radius: 7px;
  background: linear-gradient(to bottom, #e6ebf0, #b8c2cc);
  border: 1px solid #59636e; box-shadow: 0 2px 6px rgba(0, 0, 0, .5); pointer-events: none;
}
.pan-row { display: flex; align-items: center; gap: 8px; font-size: 11px; color: var(--soft) }
.pan-row input[type="range"] { flex: 1; accent-color: var(--accent); height: 24px }
.pan-val { min-width: 34px; text-align: right; font-variant-numeric: tabular-nums }
.ch-foot { display: flex; gap: 8px; padding: 8px 12px; border-top: 1px solid var(--line); background: var(--panel); flex-shrink: 0 }
.member-tag { font-size: 11px; font-weight: 700; padding: 3px 8px; border-radius: 999px; background: var(--raised); color: var(--soft) }
.ch-row.member .member-tag { background: #1e6cb0; color: #fff }

/* PIN Dialog */
dialog { background: var(--panel); color: var(--ink); border: 1px solid var(--line); border-radius: 16px; padding: 18px; width: min(320px, 92vw) }
dialog::backdrop { background: rgba(0, 0, 0, .65) }
dialog h2 { margin: 0 0 6px; font-size: 19px }
dialog input { width: 100%; margin-top: 12px; padding: 10px 12px; font-size: 20px; text-align: center; letter-spacing: .2em; background: var(--bg); border: 1px solid var(--line); border-radius: 10px }
.dlg-actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px }
.empty-note { text-align: center; color: var(--soft); padding: 28px 16px; font-size: 14px }
"""#

static let js = #"""
'use strict';
const $ = id => document.getElementById(id);
const el = (tag, props = {}, ...kids) => {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k === 'className') n.className = v;
    else if (k === 'dataset') Object.assign(n.dataset, v);
    else if (k.startsWith('on')) n[k] = v;
    else if (k.startsWith('aria-') || k === 'role' || k === 'title' || k === 'type' || k === 'htmlFor' || k === 'href' || k === 'target' || k === 'rel' || k === 'download' || k === 'min' || k === 'max' || k === 'step' || k === 'value') n.setAttribute(k === 'htmlFor' ? 'for' : k, v === true ? '' : String(v));
    else n[k] = v;
  }
  for (const c of kids.flat()) if (c != null && c !== false) n.append(c);
  return n;
};

const COLOURS = ['#6d7885', '#ff5d55', '#4bd97c', '#f2be42', '#569dff', '#c278ff', '#42d9e8', '#e6ebf0'];
const clientId = (() => {
  let id = localStorage.getItem('pmix_cid');
  if (!id) { id = 'c' + Math.random().toString(36).slice(2, 10) + Date.now().toString(36); localStorage.setItem('pmix_cid', id) }
  return id;
})();

const state = {
  screen: 'pick',
  tab: 'groups',
  filter: 'in_mix',
  editGroups: false,
  editGroupId: null,
  showUnnamed: false,
  list: null,
  aux: null,
  auxIndex: null,
  token: null,
  pollTimer: null,
  dragging: new Set(),
  holdUntil: new Map(),      // chId or "__master__" -> timestamp
  sendTimers: new Map(),
  pendingGroup: null,
  pendingSend: new Map(),
  errorList: ''
};

// Exact dMix 128 fader taper (matches DMixFader in Swift)
const FXO = 0.0002676529517952372, FYO = 23.90844819639692, FZO = -26.23877598214595;
const FQO = 12.195249692570245, FSO = -0.4878099877028098, FQ0 = 28.559933214452666, FJO = 0.055;
const poly = t => t * (FYO + t * (FZO + (FQO + FSO * t) * t));
function normToDB(t) {
  const c = Math.min(Math.max(t, 0), 1);
  if (c <= 0) return -Infinity;
  const lin = FXO * Math.exp(poly(c)) * (c < FJO ? Math.sin(FQ0 * c) : 1);
  return lin < 1e-10 ? -Infinity : 20 * Math.log10(lin);
}
function fmtDB(db) {
  if (!isFinite(db) || db <= -140) return '-∞';
  const r = Math.round(db * 10) / 10;
  return (r > 0 ? '+' : '') + r.toFixed(1) + ' dB';
}
function fmtPan(p) {
  const v = Math.round((p - 0.5) * 200);
  if (Math.abs(v) <= 2) return 'C';
  return v < 0 ? 'L' + (-v) : 'R' + v;
}

// Keep screen awake (Wake Lock on HTTPS/localhost, silent looping MP4 fallback on HTTP)
let wakeLock = null, awakeOn = false, videoUnlocked = false;
async function setAwake(on) {
  awakeOn = on;
  for (const b of [$('awake-btn'), $('pick-awake')]) {
    b.setAttribute('aria-pressed', String(on));
    b.textContent = on ? 'Awake ON' : 'Awake';
  }
  const vid = $('awake-video');
  if (on) {
    try {
      if (navigator.wakeLock) { wakeLock = await navigator.wakeLock.request('screen'); wakeLock.addEventListener('release', () => { wakeLock = null }) }
    } catch { }
    try {
      vid.hidden = false;
      vid.muted = true;
      await vid.play();
      videoUnlocked = true;
    } catch { }
  } else {
    if (wakeLock) { try { await wakeLock.release() } catch { } wakeLock = null }
    try { vid.pause(); vid.hidden = true } catch { }
  }
}
$('awake-btn').onclick = () => setAwake(!awakeOn);
$('pick-awake').onclick = () => setAwake(!awakeOn);
document.addEventListener('visibilitychange', () => { if (!document.hidden && awakeOn && !wakeLock) setAwake(true) });
document.addEventListener('pointerdown', () => {
  if (awakeOn && !videoUnlocked) { $('awake-video').play().then(() => { videoUnlocked = true }).catch(() => { }) }
}, { passive: true });

// Error helper
function showError(boxId, err) {
  const box = $(boxId);
  if (!err) { box.hidden = true; box.replaceChildren(); return }
  box.hidden = false;
  const copyBtn = el('button', { type: 'button', className: 'pill-btn', onclick: async () => {
    const txt = err.details || `${err.code}: ${err.summary}`;
    try { await navigator.clipboard.writeText(txt); copyBtn.textContent = 'Copied' }
    catch {
      const t = el('textarea', { value: txt }); document.body.append(t); t.select();
      try { document.execCommand('copy'); copyBtn.textContent = 'Copied' } catch { }
      t.remove();
    }
    setTimeout(() => { copyBtn.textContent = 'Copy Error Details' }, 1500);
  } }, 'Copy Error Details');
  const link = state.errorList ? el('a', { href: state.errorList, target: '_blank', rel: 'noreferrer' }, 'Error list') : null;
  box.replaceChildren(
    el('span', { title: state.errorList || '' }, `Error code: ${err.code} — ${err.summary}`),
    el('span', { className: 'err-actions' }, link, copyBtn)
  );
}

// Network helpers
const headers = (extra = {}) => Object.assign({ 'X-Client-Id': clientId }, state.token ? { 'X-Mix-Token': state.token } : {}, extra);
async function postAction(body) {
  const r = await fetch('/mix/action', {
    method: 'POST',
    headers: headers({ 'Content-Type': 'application/json' }),
    body: JSON.stringify(body)
  });
  const d = await r.json().catch(() => ({ ok: false }));
  if (r.status === 401 && state.auxIndex != null) {
    openPin(state.auxIndex, state.aux?.aux?.label || 'Mix');
    return false;
  }
  if (!r.ok || !d.ok) { showError('mix-error', d.error || { code: 'MS-402', summary: 'Change refused.' }); return false }
  showError('mix-error', null);
  return true;
}

// Throttled send helpers
function queueSend(key, payload) {
  state.pendingSend.set(key, payload);
  if (state.sendTimers.has(key)) return;
  postAction(payload);
  state.pendingSend.delete(key);
  const t = setTimeout(() => {
    state.sendTimers.delete(key);
    const next = state.pendingSend.get(key);
    if (next) { state.pendingSend.delete(key); queueSend(key, next) }
  }, 55);
  state.sendTimers.set(key, t);
}
function flushSend(key, payload) {
  const t = state.sendTimers.get(key);
  if (t) { clearTimeout(t); state.sendTimers.delete(key) }
  state.pendingSend.delete(key);
  postAction(payload);
}

// Screen switching
function setScreen(name) {
  state.screen = name;
  $('pick-screen').hidden = name !== 'pick';
  $('mix-screen').hidden = name !== 'mix';
  clearTimeout(state.pollTimer);
  if (name === 'pick') pollList();
  else pollAux();
}

// Pick screen
async function pollList() {
  clearTimeout(state.pollTimer);
  if (state.screen !== 'pick') return;
  try {
    const r = await fetch('/mix/list', { headers: { 'X-Client-Id': clientId } });
    const d = await r.json();
    state.list = d;
    state.errorList = d.errorList || '';
    showError('pick-error', null);
    renderPick(d);
  } catch {
    showError('pick-error', state.list?.noAnswer || { code: 'MS-403', summary: 'Can’t reach Personal Mix.' });
  }
  if (state.screen === 'pick') state.pollTimer = setTimeout(pollList, 2500);
}

function renderPick(d) {
  $('pick-version').textContent = `MixingSurface ${d.version} · built ${d.built}`;
  const status = !d.enabled ? 'Personal Mix is turned off'
    : !d.isDMix ? 'Waiting for Violet Audio dMix 128'
    : d.online ? 'Connected to dMix 128' : 'dMix 128 offline';
  $('pick-status').textContent = status;
  const notice = $('pick-notice');
  if (!d.enabled) { notice.hidden = false; notice.textContent = 'The engineer has turned off Personal Mix right now.' }
  else if (!d.isDMix) { notice.hidden = false; notice.textContent = 'Personal Mix works when MixingSurface is set to Violet Audio dMix 128.' }
  else if (!d.online) { notice.hidden = false; notice.textContent = 'Connecting to the dMix 128… mixes will update automatically once online.' }
  else { notice.hidden = true }

  const list = $('aux-list');
  if (!d.auxes || !d.auxes.length) {
    list.replaceChildren(el('p', { className: 'empty-note' }, 'No mixes are enabled.'));
    return;
  }
  list.replaceChildren(...d.auxes.map(a => {
    const card = el('button', { type: 'button', className: 'aux-card', onclick: () => chooseAux(a) },
      el('strong', {}, a.label),
      el('div', { className: 'aux-meta' },
        el('span', {}, a.stereo ? `Aux ${a.number}–${a.pairNumber}` : `Aux ${a.number}`),
        a.stereo ? el('span', { className: 'badge' }, 'Stereo') : null,
        a.hasPin ? el('span', { className: 'badge lock' }, 'PIN') : null
      )
    );
    card.style.setProperty('--stripe', COLOURS[a.colour] || COLOURS[0]);
    return card;
  }));
}

let pinAux = null;
function chooseAux(a) {
  const saved = localStorage.getItem('pmix_tok_' + a.index) || '';
  state.auxIndex = a.index;
  state.token = saved || null;
  if (a.hasPin && !saved) { openPin(a.index, a.label); return }
  localStorage.setItem('pmix_last_aux', String(a.index));
  setScreen('mix');
}

function openPin(auxIdx, label) {
  pinAux = auxIdx;
  $('pin-title').textContent = label;
  $('pin-desc').textContent = 'Enter the PIN for this mix.';
  $('pin-input').value = '';
  showError('pin-error', null);
  if (!$('pin-dialog').open) $('pin-dialog').showModal();
  setTimeout(() => $('pin-input').focus(), 50);
}
$('pin-cancel').onclick = () => { $('pin-dialog').close(); setScreen('pick') };
$('pin-form').onsubmit = async e => {
  e.preventDefault();
  const pin = $('pin-input').value.trim();
  const r = await fetch('/mix/auth', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Client-Id': clientId },
    body: JSON.stringify({ aux: pinAux, pin })
  });
  const d = await r.json().catch(() => ({ ok: false }));
  if (!r.ok || !d.ok) { showError('pin-error', d.error || { code: 'MS-404', summary: 'Wrong PIN.' }); return }
  state.token = d.token;
  state.auxIndex = pinAux;
  localStorage.setItem('pmix_tok_' + pinAux, d.token);
  localStorage.setItem('pmix_last_aux', String(pinAux));
  $('pin-dialog').close();
  setScreen('mix');
};

// Aux polling & state merge
async function pollAux() {
  clearTimeout(state.pollTimer);
  if (state.screen !== 'mix' || state.auxIndex == null) return;
  try {
    const r = await fetch('/mix/state?aux=' + encodeURIComponent(state.auxIndex), { headers: headers() });
    if (r.status === 401) {
      localStorage.removeItem('pmix_tok_' + state.auxIndex);
      state.token = null;
      openPin(state.auxIndex, state.aux?.aux?.label || 'Mix');
      return;
    }
    if (!r.ok) {
      const d = await r.json().catch(() => ({}));
      showError('mix-error', d.error || { code: 'MS-403', summary: 'Mix unavailable.' });
      return;
    }
    const next = await r.json();
    const now = performance.now();
    if (state.aux) {
      // Preserve locally dragged values for 400 ms so polls never fight the finger
      const prevById = new Map(state.aux.channels.map(c => [c.id, c]));
      for (const ch of next.channels) {
        if (state.dragging.has(ch.id) || (state.holdUntil.get(ch.id) || 0) > now) {
          const old = prevById.get(ch.id);
          if (old) { ch.norm = old.norm; ch.db = old.db; ch.muted = old.muted; ch.pan = old.pan }
        }
      }
      if (state.dragging.has('__master__') || (state.holdUntil.get('__master__') || 0) > now) {
        next.master.norm = state.aux.master.norm;
        next.master.db = state.aux.master.db;
        next.master.muted = state.aux.master.muted;
      }
      if (state.editGroups) next.groups = state.aux.groups;
    }
    state.aux = next;
    renderMix(next);
  } catch {
    showError('mix-error', state.list?.noAnswer || { code: 'MS-403', summary: 'Lost connection to MixingSurface.' });
  }
  if (state.screen === 'mix') state.pollTimer = setTimeout(pollAux, state.dragging.size ? 900 : 350);
}

function channelById(id) {
  return state.aux ? state.aux.channels.find(c => c.id === id) : null;
}

function groupMetrics(g) {
  const members = g.channels.map(channelById).filter(Boolean);
  let maxNorm = 0, meter = 0, allMuted = members.length > 0;
  for (const m of members) {
    if (m.norm > maxNorm) maxNorm = m.norm;
    if (m.meter > meter) meter = m.meter;
    if (!m.muted) allMuted = false;
  }
  return { members, maxNorm, meter, allMuted };
}

// Rendering
function renderMix(d) {
  $('conn-dot').className = 'dot' + (d.online ? ' on' : '');
  $('mix-title').textContent = d.aux.label;
  const sub = d.aux.stereo ? `Aux ${d.aux.number}–${d.aux.pairNumber} Stereo` : `Aux ${d.aux.number} Mono`;
  $('mix-sub').textContent = d.online ? `${sub} · Max ${fmtDB(d.maxLevelDB)}` : `${sub} · Offline`;

  $('tab-groups').setAttribute('aria-selected', String(state.tab === 'groups'));
  $('tab-channels').setAttribute('aria-selected', String(state.tab === 'channels'));
  $('groups-view').hidden = state.tab !== 'groups';
  $('channels-view').hidden = state.tab !== 'channels';

  if (state.tab === 'groups') renderGroups(d);
  else renderChannels(d);
}

function makeVerticalFader(opts) {
  // Relative drag: touching the fader never jumps the level.
  const wrap = el('div', { className: 'vfader' });
  const meter = el('div', { className: 'vf-meter' });
  const meterFill = el('div', { className: 'vf-meter-fill' });
  meter.append(meterFill);
  const rail = el('div', { className: 'vf-rail' });
  const fill = el('div', { className: 'vf-fill' });
  rail.append(fill);
  const cap = el('div', { className: 'vf-cap' });
  const thumb = el('div', { className: 'vf-thumb' });
  wrap.append(meter, rail, cap, thumb);

  const update = (norm, mVal, capNorm) => {
    const pct = Math.min(Math.max(norm, 0), 1) * 100;
    fill.style.height = pct + '%';
    thumb.style.bottom = `calc(12px + (100% - 24px) * ${pct / 100})`;
    meterFill.style.height = Math.min(Math.max(mVal, 0), 1) * 100 + '%';
    const cPct = Math.min(Math.max(capNorm, 0), 1);
    cap.style.bottom = `calc(12px + (100% - 24px) * ${cPct})`;
    cap.hidden = capNorm >= 0.999;
  };
  update(opts.norm, opts.meter, opts.capNorm);

  let drag = null;
  wrap.onpointerdown = e => {
    e.preventDefault();
    wrap.setPointerCapture(e.pointerId);
    const rect = wrap.getBoundingClientRect();
    drag = { id: e.pointerId, startY: e.clientY, height: Math.max(rect.height - 24, 60), snap: opts.onStart() };
  };
  wrap.onpointermove = e => {
    if (!drag || e.pointerId !== drag.id) return;
    const delta = (drag.startY - e.clientY) / drag.height;
    opts.onMove(delta, drag.snap);
  };
  const end = e => {
    if (!drag || e.pointerId !== drag.id) return;
    const d = drag; drag = null;
    try { wrap.releasePointerCapture(e.pointerId) } catch { }
    opts.onEnd(d.snap);
  };
  wrap.onpointerup = end;
  wrap.onpointercancel = end;

  return { wrap, update };
}

let groupNodes = new Map();
let masterNode = null;

function renderGroups(d) {
  const scroll = $('groups-scroll');
  const wantedIds = new Set(d.groups.map(g => g.id));
  for (const [id, node] of groupNodes) { if (!wantedIds.has(id)) { node.root.remove(); groupNodes.delete(id) } }

  d.groups.forEach(g => {
    const info = groupMetrics(g);
    let node = groupNodes.get(g.id);
    if (!node) {
      const head = el('button', { type: 'button', className: 'g-head', onclick: () => {
        state.filter = 'grp:' + g.id;
        state.tab = 'channels';
        renderMix(state.aux);
      } }, el('strong', {}), el('span', {}));
      const dbLbl = el('div', { className: 'g-db' });
      const muteBtn = el('button', { type: 'button', className: 'mute-btn', onclick: () => {
        const cur = groupMetrics(g);
        const nextMuted = !cur.allMuted;
        const holdEnd = performance.now() + 500;
        for (const m of cur.members) { m.muted = nextMuted; state.holdUntil.set(m.id, holdEnd) }
        muteBtn.classList.toggle('on', nextMuted);
        postAction({ aux: state.auxIndex, action: 'groupMute', groupId: g.id, muted: nextMuted });
      } }, 'MUTE');
      const fader = makeVerticalFader({
        norm: info.maxNorm, meter: info.meter, capNorm: d.capNorm,
        onStart: () => {
          const live = state.aux.groups.find(x => x.id === g.id);
          const members = live ? live.channels.map(channelById).filter(Boolean) : [];
          const hasHot = members.some(m => m.norm > 0.001);
          const anchors = members.map(m => ({ ch: m, norm: m.norm }));
          for (const a of anchors) state.dragging.add(a.ch.id);
          return { anchors, hasHot };
        },
        onMove: (delta, snap) => {
          if (!snap.anchors.length) return;
          const cap = state.aux.capNorm;
          const levels = [];
          let peak = 0;
          for (const a of snap.anchors) {
            if (snap.hasHot && a.norm <= 0.001) {
              // Preserve silent channels when raising an active group
              levels.push({ channel: a.ch.id, norm: 0 });
              continue;
            }
            const next = Math.min(Math.max(a.norm + delta, 0), a.norm > cap ? a.norm : cap);
            a.ch.norm = next;
            a.ch.db = normToDB(next);
            if (next > peak) peak = next;
            levels.push({ channel: a.ch.id, norm: next });
          }
          fader.update(peak, groupMetrics(g).meter, cap);
          dbLbl.textContent = fmtDB(normToDB(peak));
          queueSend('grp:' + g.id, { aux: state.auxIndex, action: 'groupLevels', levels });
        },
        onEnd: snap => {
          const holdEnd = performance.now() + 450;
          const levels = [];
          for (const a of snap.anchors) {
            state.dragging.delete(a.ch.id);
            state.holdUntil.set(a.ch.id, holdEnd);
            levels.push({ channel: a.ch.id, norm: a.ch.norm });
          }
          if (levels.length) flushSend('grp:' + g.id, { aux: state.auxIndex, action: 'groupLevels', levels });
        }
      });
      const root = el('div', { className: 'g-strip' }, head, fader.wrap, dbLbl, d.allowMute ? muteBtn : null);
      node = { root, head, dbLbl, muteBtn, fader };
      groupNodes.set(g.id, node);
      scroll.append(root);
    }
    node.root.style.setProperty('--stripe', COLOURS[g.colour] || COLOURS[0]);
    node.head.firstChild.textContent = g.name;
    node.head.lastChild.textContent = info.members.length === 1 ? '1 ch' : `${info.members.length} ch`;
    node.muteBtn.hidden = !d.allowMute;
    node.muteBtn.classList.toggle('on', info.allMuted && info.members.length > 0);
    if (!info.members.some(m => state.dragging.has(m.id))) {
      node.fader.update(info.maxNorm, info.meter, d.capNorm);
      node.dbLbl.textContent = info.members.length ? fmtDB(normToDB(info.maxNorm)) : 'Empty';
    }
  });

  const pin = $('master-pin');
  pin.hidden = !d.allowMaster;
  if (d.allowMaster) {
    if (!masterNode) {
      const head = el('div', { className: 'g-head static' }, el('strong', {}, 'Master'), el('span', {}, 'My Mix'));
      const dbLbl = el('div', { className: 'g-db' });
      const muteBtn = el('button', { type: 'button', className: 'mute-btn', onclick: () => {
        const nextMuted = !state.aux.master.muted;
        state.aux.master.muted = nextMuted;
        state.holdUntil.set('__master__', performance.now() + 500);
        muteBtn.classList.toggle('on', nextMuted);
        postAction({ aux: state.auxIndex, action: 'masterMute', muted: nextMuted });
      } }, 'MUTE');
      const fader = makeVerticalFader({
        norm: d.master.norm, meter: d.master.meter, capNorm: d.capNorm,
        onStart: () => {
          state.dragging.add('__master__');
          return { norm: state.aux.master.norm };
        },
        onMove: (delta, snap) => {
          const cap = state.aux.capNorm;
          const next = Math.min(Math.max(snap.norm + delta, 0), snap.norm > cap ? snap.norm : cap);
          state.aux.master.norm = next;
          state.aux.master.db = normToDB(next);
          fader.update(next, state.aux.master.meter, cap);
          dbLbl.textContent = fmtDB(state.aux.master.db);
          queueSend('__master__', { aux: state.auxIndex, action: 'masterLevel', norm: next });
        },
        onEnd: () => {
          state.dragging.delete('__master__');
          state.holdUntil.set('__master__', performance.now() + 450);
          flushSend('__master__', { aux: state.auxIndex, action: 'masterLevel', norm: state.aux.master.norm });
        }
      });
      const root = el('div', { className: 'g-strip master' }, head, fader.wrap, dbLbl, muteBtn);
      masterNode = { root, dbLbl, muteBtn, fader };
      pin.replaceChildren(root);
    }
    if (!state.dragging.has('__master__')) {
      masterNode.fader.update(d.master.norm, d.master.meter, d.capNorm);
      masterNode.dbLbl.textContent = fmtDB(d.master.db);
      masterNode.muteBtn.classList.toggle('on', d.master.muted);
    }
  }
}

function makeHorizontalFader(ch, capNorm) {
  const wrap = el('div', { className: 'hfader' });
  const rail = el('div', { className: 'hf-rail' });
  const meter = el('div', { className: 'hf-meter' });
  const fill = el('div', { className: 'hf-fill' });
  rail.append(meter, fill);
  const cap = el('div', { className: 'hf-cap' });
  const thumb = el('div', { className: 'hf-thumb' });
  wrap.append(rail, cap, thumb);

  const update = (norm, mVal, cNorm) => {
    const pct = Math.min(Math.max(norm, 0), 1) * 100;
    fill.style.width = pct + '%';
    thumb.style.left = pct + '%';
    meter.style.width = Math.min(Math.max(mVal, 0), 1) * 100 + '%';
    cap.style.left = Math.min(Math.max(cNorm, 0), 1) * 100 + '%';
    cap.hidden = cNorm >= 0.999;
  };
  update(ch.norm, ch.meter, capNorm);

  let drag = null;
  wrap.onpointerdown = e => {
    if (state.editGroups) return;
    e.preventDefault();
    wrap.setPointerCapture(e.pointerId);
    const rect = wrap.getBoundingClientRect();
    const live = channelById(ch.id);
    if (!live) return;
    state.dragging.add(ch.id);
    drag = { id: e.pointerId, startX: e.clientX, width: Math.max(rect.width, 80), startNorm: live.norm };
  };
  wrap.onpointermove = e => {
    if (!drag || e.pointerId !== drag.id) return;
    const live = channelById(ch.id);
    if (!live) return;
    const delta = (e.clientX - drag.startX) / drag.width;
    const capN = state.aux.capNorm;
    const next = Math.min(Math.max(drag.startNorm + delta, 0), drag.startNorm > capN ? drag.startNorm : capN);
    live.norm = next;
    live.db = normToDB(next);
    update(next, live.meter, capN);
    const lbl = wrap.closest('.ch-row')?.querySelector('.ch-db');
    if (lbl) lbl.textContent = fmtDB(live.db);
    queueSend('ch:' + ch.id, { aux: state.auxIndex, action: 'sendLevel', channel: ch.id, norm: next });
  };
  const end = e => {
    if (!drag || e.pointerId !== drag.id) return;
    drag = null;
    try { wrap.releasePointerCapture(e.pointerId) } catch { }
    const live = channelById(ch.id);
    state.dragging.delete(ch.id);
    state.holdUntil.set(ch.id, performance.now() + 450);
    if (live) flushSend('ch:' + ch.id, { aux: state.auxIndex, action: 'sendLevel', channel: ch.id, norm: live.norm });
  };
  wrap.onpointerup = end;
  wrap.onpointercancel = end;

  return { wrap, update };
}

let channelNodes = new Map();
let lastFilterKey = '';

function renderChannels(d) {
  const pills = $('filter-pills');
  const assigned = new Set(d.groups.flatMap(g => g.channels));
  const pillDefs = [['in_mix', 'In My Mix'], ...d.groups.map(g => ['grp:' + g.id, g.name]), ['all', 'All']];
  pills.replaceChildren(...pillDefs.map(([id, label]) =>
    el('button', { type: 'button', className: 'pill', 'aria-pressed': String(state.filter === id), onclick: () => {
      state.filter = id;
      renderChannels(state.aux);
    } }, label)
  ));

  $('edit-groups-btn').setAttribute('aria-pressed', String(state.editGroups));
  $('edit-groups-btn').textContent = state.editGroups ? 'Done' : 'Edit Groups';
  $('group-editor').hidden = !state.editGroups;

  if (state.editGroups) {
    if (!state.editGroupId || !d.groups.some(g => g.id === state.editGroupId)) {
      state.editGroupId = d.groups[0]?.id || null;
    }
    const curG = d.groups.find(g => g.id === state.editGroupId);
    $('ge-tabs').replaceChildren(...d.groups.map(g =>
      el('button', { type: 'button', className: 'pill', 'aria-pressed': String(g.id === state.editGroupId), onclick: () => {
        state.editGroupId = g.id;
        renderChannels(state.aux);
      } }, g.name)
    ));
    $('ge-add').disabled = d.groups.length >= 6;
    $('ge-del').disabled = d.groups.length <= 1;
    if (curG && document.activeElement !== $('ge-name')) $('ge-name').value = curG.name;
    $('ge-colours').replaceChildren(...[1, 2, 3, 4, 5, 6, 7].map(idx => {
      const btn = el('button', { type: 'button', className: 'cdot', 'aria-pressed': String(curG?.colour === idx), onclick: () => {
        if (!curG) return;
        curG.colour = idx;
        saveGroupsNow();
        renderChannels(state.aux);
      } });
      btn.style.background = COLOURS[idx];
      return btn;
    }));
  }

  let rows = d.channels;
  if (!state.editGroups) {
    if (state.filter === 'in_mix') {
      rows = rows.filter(c => c.db > -140 || assigned.has(c.id));
    } else if (state.filter.startsWith('grp:')) {
      const g = d.groups.find(x => x.id === state.filter.slice(4));
      const set = new Set(g ? g.channels : []);
      rows = rows.filter(c => set.has(c.id));
    }
  }
  const unnamedCount = rows.filter(c => !c.named).length;
  if (!state.showUnnamed && state.filter === 'all') {
    const namedRows = rows.filter(c => c.named || c.db > -140 || assigned.has(c.id));
    if (namedRows.length) rows = namedRows;
  }

  const toggleUnnamed = $('toggle-unnamed');
  toggleUnnamed.hidden = !(state.filter === 'all' && unnamedCount > 0);
  toggleUnnamed.setAttribute('aria-pressed', String(state.showUnnamed));
  toggleUnnamed.textContent = state.showUnnamed ? 'Hide unnamed' : `Show unnamed (${unnamedCount})`;

  const showAll = $('show-all-btn');
  showAll.hidden = !(state.filter !== 'all' && !state.editGroups);
  showAll.textContent = 'Show all channels';

  const curG = state.editGroups ? d.groups.find(g => g.id === state.editGroupId) : null;
  const memberSet = new Set(curG ? curG.channels : []);
  const filterKey = `${state.filter}|${state.editGroups}|${state.editGroupId}|${state.showUnnamed}|${d.aux.stereo}|${d.allowPan}|${d.allowMute}`;
  const listEl = $('ch-list');
  if (filterKey !== lastFilterKey) {
    lastFilterKey = filterKey;
    channelNodes.clear();
    listEl.replaceChildren();
  }

  if (!rows.length) {
    listEl.replaceChildren(el('p', { className: 'empty-note' }, state.filter === 'in_mix'
      ? 'No channels are active in this mix yet. Tap All or Edit Groups to add channels.'
      : 'No channels in this group yet. Tap Edit Groups to assign channels.'));
    return;
  }

  const seenIds = new Set(rows.map(c => c.id));
  for (const [id, node] of channelNodes) { if (!seenIds.has(id)) { node.row.remove(); channelNodes.delete(id) } }

  rows.forEach(c => {
    let node = channelNodes.get(c.id);
    if (!node) {
      const fader = makeHorizontalFader(c, d.capNorm);
      const dbLbl = el('span', { className: 'ch-db' });
      const muteBtn = el('button', { type: 'button', className: 'ch-mute', onclick: e => {
        e.stopPropagation();
        const live = channelById(c.id);
        if (!live) return;
        const nextMuted = !live.muted;
        live.muted = nextMuted;
        state.holdUntil.set(c.id, performance.now() + 500);
        muteBtn.classList.toggle('on', nextMuted);
        postAction({ aux: state.auxIndex, action: 'sendMute', channel: c.id, muted: nextMuted });
      } }, 'MUTE');
      const memberTag = el('span', { className: 'member-tag' });
      const top = el('div', { className: 'ch-top' },
        el('div', { className: 'ch-title' }, el('strong', {}, c.name), el('span', {}, c.defaultName)),
        el('div', { className: 'ch-controls' }, state.editGroups ? memberTag : [dbLbl, d.allowMute ? muteBtn : null])
      );
      let panRow = null, panInput = null, panVal = null;
      if (!state.editGroups && d.aux.stereo && d.allowPan) {
        panVal = el('span', { className: 'pan-val' });
        panInput = el('input', { type: 'range', min: '0', max: '1', step: '0.01', value: String(c.pan),
          oninput: e => {
            const live = channelById(c.id);
            if (!live) return;
            const v = Number(e.target.value);
            live.pan = v;
            state.holdUntil.set(c.id, performance.now() + 500);
            panVal.textContent = fmtPan(v);
            queueSend('pan:' + c.id, { aux: state.auxIndex, action: 'sendPan', channel: c.id, pan: v });
          },
          ondblclick: () => {
            const live = channelById(c.id);
            if (!live) return;
            live.pan = 0.5;
            panInput.value = '0.5';
            panVal.textContent = 'C';
            flushSend('pan:' + c.id, { aux: state.auxIndex, action: 'sendPan', channel: c.id, pan: 0.5 });
          }
        });
        panRow = el('div', { className: 'pan-row' }, el('span', {}, 'L'), panInput, el('span', {}, 'R'), panVal);
      }
      const row = el('div', { className: 'ch-row' + (state.editGroups ? ' editing' : '') },
        top,
        state.editGroups ? null : fader.wrap,
        panRow
      );
      if (state.editGroups) {
        row.onclick = () => {
          const g = state.aux.groups.find(x => x.id === state.editGroupId);
          if (!g) return;
          const idx = g.channels.indexOf(c.id);
          if (idx >= 0) g.channels.splice(idx, 1);
          else g.channels.push(c.id);
          saveGroupsNow();
          renderChannels(state.aux);
        };
      }
      node = { row, fader, dbLbl, muteBtn, memberTag, panInput, panVal };
      channelNodes.set(c.id, node);
      listEl.append(row);
    }
    node.row.style.setProperty('--stripe', COLOURS[c.colour] || COLOURS[0]);
    if (state.editGroups) {
      const isMem = memberSet.has(c.id);
      node.row.classList.toggle('member', isMem);
      node.memberTag.textContent = isMem ? 'In group' : 'Add';
    } else if (!state.dragging.has(c.id)) {
      node.fader.update(c.norm, c.meter, d.capNorm);
      node.dbLbl.textContent = fmtDB(c.db);
      node.muteBtn.classList.toggle('on', c.muted);
      if (node.panInput && document.activeElement !== node.panInput) {
        node.panInput.value = String(c.pan);
        node.panVal.textContent = fmtPan(c.pan);
      }
    }
  });
}

function saveGroupsNow() {
  if (!state.aux) return;
  postAction({ aux: state.auxIndex, action: 'saveGroups', groups: state.aux.groups });
}

// Controls
$('tab-groups').onclick = () => { state.tab = 'groups'; state.editGroups = false; if (state.aux) renderMix(state.aux) };
$('tab-channels').onclick = () => { state.tab = 'channels'; if (state.aux) renderMix(state.aux) };
$('back-btn').onclick = () => {
  localStorage.removeItem('pmix_last_aux');
  state.aux = null; state.auxIndex = null; state.editGroups = false;
  groupNodes.clear(); $('groups-scroll').replaceChildren();
  masterNode = null; $('master-pin').replaceChildren();
  channelNodes.clear(); lastFilterKey = '';
  setScreen('pick');
};
$('edit-groups-btn').onclick = () => { state.editGroups = !state.editGroups; if (state.aux) renderChannels(state.aux) };
$('toggle-unnamed').onclick = () => { state.showUnnamed = !state.showUnnamed; if (state.aux) renderChannels(state.aux) };
$('show-all-btn').onclick = () => { state.filter = 'all'; if (state.aux) renderChannels(state.aux) };
$('ge-name').oninput = e => {
  const g = state.aux?.groups.find(x => x.id === state.editGroupId);
  if (!g) return;
  g.name = e.target.value.slice(0, 20);
};
$('ge-name').onchange = () => { saveGroupsNow(); if (state.aux) renderChannels(state.aux) };
$('ge-add').onclick = () => {
  if (!state.aux || state.aux.groups.length >= 6) return;
  const id = 'g' + Math.random().toString(36).slice(2, 7);
  state.aux.groups.push({ id, name: 'Group ' + (state.aux.groups.length + 1), colour: (state.aux.groups.length % 7) + 1, channels: [] });
  state.editGroupId = id;
  saveGroupsNow();
  renderChannels(state.aux);
};
$('ge-del').onclick = () => {
  if (!state.aux || state.aux.groups.length <= 1) return;
  state.aux.groups = state.aux.groups.filter(g => g.id !== state.editGroupId);
  state.editGroupId = state.aux.groups[0].id;
  saveGroupsNow();
  renderChannels(state.aux);
};

// Startup: reopen last mix automatically if remembered
const lastAux = localStorage.getItem('pmix_last_aux');
if (lastAux != null && /^\d+$/.test(lastAux)) {
  state.auxIndex = Number(lastAux);
  state.token = localStorage.getItem('pmix_tok_' + lastAux) || null;
  setScreen('mix');
} else {
  setScreen('pick');
}
"""#
}
