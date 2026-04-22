-- setup_html.lua
--
-- Renders a single self-contained HTML page (inline CSS, vanilla JS, no
-- external dependencies) shown to the user during onboarding.
--
-- Layout:
--   * EN/KO language tabs (vanilla JS show/hide -- works in any webview)
--   * One token input + one "Complete Setup" button
--     -> persists the token (if any) AND swaps the device to the main profile
--
-- Korean tone: 존댓말 (polite form).

local M = {}

local function esc(s)
  s = tostring(s or "")
  s = s:gsub("&", "&amp;")
       :gsub("<", "&lt;")
       :gsub(">", "&gt;")
       :gsub('"', "&quot;")
       :gsub("'", "&#39;")
  return s
end

local STYLE = [[
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
         max-width: 720px; margin: 16px auto; padding: 0 16px; color: #222; }
  h1 { font-size: 1.4rem; margin: 8px 0 4px; }
  h2 { font-size: 1.05rem; margin: 18px 0 6px; color: #333; }
  .meta { color: #666; font-size: 0.85rem; margin-bottom: 12px; }
  .lang-tabs { margin-bottom: 12px; }
  .lang-tabs button { border: 1px solid #ccc; background: #fff; padding: 4px 12px;
                      cursor: pointer; font-size: 0.85rem; }
  .lang-tabs button.active { background: #1e88e5; color: #fff; border-color: #1e88e5; }
  .row { margin: 8px 0; padding: 10px; border: 1px solid #eee; border-radius: 4px; }
  .row pre { background: #fafafa; padding: 6px; font-size: 0.8rem;
             max-height: 220px; overflow: auto; margin: 6px 0 0;
             white-space: pre-wrap; word-break: break-all; }
  .warning { background: #fff3cd; border: 1px solid #ffeeba; padding: 8px;
             border-radius: 4px; font-size: 0.85rem; margin: 12px 0; }
  .info { background: #e3f2fd; border: 1px solid #90caf9; padding: 8px;
          border-radius: 4px; font-size: 0.85rem; margin: 8px 0; }
  input[type=text] { padding: 6px 8px; font-size: 0.95rem; width: 100%;
                     box-sizing: border-box; margin: 4px 0 8px; }
  .complete-btn { background: #2e7d32; color: #fff; border: 0; padding: 12px 24px;
                  font-size: 1rem; border-radius: 4px; cursor: pointer; width: 100%; }
  .complete-btn:hover { background: #1b5e20; }
  .complete-btn:disabled { background: #9e9e9e; cursor: not-allowed; }
  .helper { font-size: 0.8rem; color: #666; margin: 4px 0; }
  .stored { font-size: 0.85rem; color: #555; }
  /* Fallback only -- the JS in setLang() also sets style.display directly */
  [data-lang="en"] .ko, [data-lang="ko"] .en { display: none; }
</style>
]]

local SCRIPT = [[
<script>
  // ----- i18n: explicit JS show/hide ---------------------------------------
  function setLang(code) {
    document.body.dataset.lang = code;
    document.querySelectorAll('.en').forEach(el => {
      if (el.parentElement && el.parentElement.classList.contains('lang-tabs')) return;
      el.style.display = (code === 'en') ? '' : 'none';
    });
    document.querySelectorAll('.ko').forEach(el => {
      if (el.parentElement && el.parentElement.classList.contains('lang-tabs')) return;
      el.style.display = (code === 'ko') ? '' : 'none';
    });
    document.querySelectorAll('.lang-tabs button')
      .forEach(b => b.classList.toggle('active', b.dataset.lang === code));
    try { localStorage.setItem('ebbd_lang', code); } catch (_) {}
  }
  (function initLang() {
    let pref = null;
    try { pref = localStorage.getItem('ebbd_lang'); } catch (_) {}
    if (!pref) pref = (navigator.language || 'en').toLowerCase().startsWith('ko') ? 'ko' : 'en';
    setLang(pref);
  })();

  // ----- helpers ------------------------------------------------------------
  function fmt(data) {
    return (typeof data === 'string') ? data : JSON.stringify(data, null, 2);
  }
  async function fetchT(url, opts) {
    opts = opts || {};
    const ctl = new AbortController();
    const t = setTimeout(() => ctl.abort(), 12000);
    try {
      return await fetch(url, Object.assign({ signal: ctl.signal }, opts));
    } finally { clearTimeout(t); }
  }
  async function readBody(r) {
    const ct = (r.headers.get('content-type') || '').toLowerCase();
    if (ct.indexOf('application/json') >= 0) {
      try { return await r.json(); } catch (_) {}
    }
    return await r.text();
  }

  // ----- complete setup (saves token + swaps profile) ----------------------
  async function completeSetup() {
    const btn   = document.getElementById('complete-btn');
    const input = document.getElementById('token-input');
    const out   = document.getElementById('out-complete');
    const slot  = document.body.dataset.slot || '1';
    btn.disabled = true;
    out.textContent = 'Submitting...';
    try {
      // Slot is sent as both query param AND form field so the server can
      // pick the right device regardless of which one it inspects first.
      const body = 'slot=' + encodeURIComponent(slot)
                 + '&token=' + encodeURIComponent(input.value || '');
      const r = await fetchT('/complete-setup?slot=' + encodeURIComponent(slot), {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8' },
        body: body,
      });
      const j = await readBody(r);
      out.textContent = '> POST /complete-setup\n> HTTP ' + r.status + '\n\n' + fmt(j);
      if (r.ok) {
        const stored = document.getElementById('stored-token');
        if (stored && j && j.masked) stored.textContent = j.masked;
        btn.textContent = 'Done -- reopen the device in SmartThings';
      } else {
        btn.disabled = false;
      }
    } catch (e) {
      out.textContent = '[error] ' + ((e && e.message) || String(e));
      btn.disabled = false;
    }
    return false;
  }
</script>
]]

function M.render(ctx)
  ctx = ctx or {}
  local bip   = esc(ctx.bridge_ip   or "")
  local bport = esc(ctx.bridge_port or "8088")
  local masked = esc(ctx.masked_token or "(none)")
  local slot  = esc(ctx.slot or "1")

  return table.concat({
    [[<!DOCTYPE html><html><head><meta charset="utf-8">]],
    [[<meta name="viewport" content="width=device-width, initial-scale=1">]],
    [[<title>EdgeBridge Base - Setup</title>]],
    STYLE,
    [[</head>]],
    string.format([[<body data-lang="en" data-bridge-ip="%s" data-bridge-port="%s" data-slot="%s">]],
      bip, bport, slot),

    [[<div class="lang-tabs">]],
    [[<button data-lang="en" onclick="setLang('en')">EN</button>]],
    [[<button data-lang="ko" onclick="setLang('ko')">KO</button>]],
    [[</div>]],

    [[<h1><span class="en">EdgeBridge Base &mdash; Setup</span>]],
    [[<span class="ko">EdgeBridge Base &mdash; 설정</span></h1>]],
    string.format([[<div class="meta">Bridge: <code>%s:%s</code></div>]], bip, bport),

    [[<div class="warning">]],
    [[<span class="en"><b>DEMO ONLY:</b> tokens stored on this page are visible to ]]
      .. [[anyone on your LAN with access to the bridge URL. Do not paste production credentials.</span>]],
    [[<span class="ko"><b>데모 전용:</b> 이 페이지에 저장된 토큰은 LAN의 누구나 볼 수 있습니다. ]]
      .. [[실제 서비스 자격증명은 입력하지 마세요.</span>]],
    [[</div>]],

    -- ===== Single-step: token input + Complete Setup =====
    [[<div class="info">]],
    [[<span class="en">Type any sample token below (optional, UTF-8 / Korean / emoji all OK), ]]
      .. [[then click <b>Complete Setup</b>. The driver persists the token and swaps this ]]
      .. [[device from the <code>setup</code> profile to <code>main</code> -- the setup card ]]
      .. [[disappears and a momentary push button + status switch take its place.</span>]],
    [[<span class="ko">아래에 샘플 토큰을 입력하시고 (선택, UTF-8 / 한글 / 이모지 모두 가능) ]]
      .. [[<b>Complete Setup</b>을 눌러주세요. 드라이버가 토큰을 저장하고 이 디바이스를 ]]
      .. [[<code>setup</code>에서 <code>main</code> 프로파일로 전환합니다 -- setup 카드는 ]]
      .. [[사라지고 모멘터리 푸시 버튼과 상태 스위치가 자리잡습니다.</span>]],
    [[</div>]],

    [[<div class="row">]],
    [[<label for="token-input">]],
    [[<span class="en">Sample token (optional)</span>]],
    [[<span class="ko">샘플 토큰 (선택)</span>]],
    [[</label>]],
    [[<input id="token-input" type="text" placeholder="Paste any sample token (한글 OK)" />]],
    string.format([[<div class="stored"><span class="en">Currently stored:</span><span class="ko">현재 저장된 값:</span> <code id="stored-token">%s</code></div>]],
      masked),
    [[<p class="helper">]],
    [[<span class="en">In a real driver this would be an OAuth access token / API key obtained ]]
      .. [[from your service's auth flow. The stored value is masked above.</span>]],
    [[<span class="ko">실제 드라이버에서는 OAuth 액세스 토큰이나 API 키 자리입니다. ]]
      .. [[저장된 값은 위에 마스킹되어 표시됩니다.</span></p>]],
    [[</div>]],

    [[<div style="margin:16px 0">]],
    [[<button id="complete-btn" class="complete-btn" onclick="completeSetup()">]],
    [[<span class="en">Complete Setup</span><span class="ko">설정 완료</span></button>]],
    [[</div>]],
    [[<pre id="out-complete"></pre>]],
    [[<p class="helper">]],
    [[<span class="en">After clicking, reopen the device in the SmartThings app to see the new profile.</span>]],
    [[<span class="ko">버튼을 누르신 뒤 SmartThings 앱에서 이 디바이스를 다시 열면 새 프로파일이 보입니다.</span></p>]],

    SCRIPT,
    [[</body></html>]],
  })
end

return M
