(() => {
  const host = location.hostname;
  if (!/(^|\.)(youtube|youtube-nocookie)\.com$/.test(host)) return;
  if (window.__simpleYt) return;
  Object.defineProperty(window, '__simpleYt', { value: true });

  // ---- 1. Remove the ad schedule from player data -------------------------------------
  const AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams', 'adBreakParams', 'adClientParams'];
  const AD_TEXT = new RegExp('"(?:' + AD_KEYS.join('|') + '|adSlotRenderer)"');
  const nativeParse = JSON.parse;
  // Some navigation responses wrap the player as a JSON string. Only inspect
  // explicit player fields, never strings such as titles, subtitles or URLs.
  const stripPlayer = (o, depth = 0) => {
    if (!o || typeof o !== 'object') return;
    for (const k of AD_KEYS) if (k in o) delete o[k];
    for (const key of ['playerResponse', 'player_response']) {
      const value = o[key];
      if (!value) continue;
      if (typeof value === 'string') {
        if (depth >= 12 || !AD_TEXT.test(value)) continue;
        try {
          const data = nativeParse(value);
          deepPrune(data, depth + 1);
          o[key] = JSON.stringify(data);
        } catch (_) {}
      } else if (typeof value === 'object') {
        for (const k of AD_KEYS) if (k in value) delete value[k];
      }
    }
  };
  // Only walk complete feeds if there may be ad slots. Bound work on nested
  // objects, and keep the player's own streaming data untouched.
  const deepPrune = (o, depth) => {
    if (!o || typeof o !== 'object' || depth > 12) return;
    if (Array.isArray(o)) {
      for (let i = o.length - 1; i >= 0; i--) {
        const x = o[i];
        if (x?.adSlotRenderer || x?.richItemRenderer?.content?.adSlotRenderer) o.splice(i, 1);
        else deepPrune(x, depth + 1);
      }
      return;
    }
    for (const k of Object.keys(o)) {
      if (AD_KEYS.includes(k)) delete o[k];
      else if ((k === 'playerResponse' || k === 'player_response') && typeof o[k] === 'string') stripPlayer(o, depth);
      else if (k !== 'streamingData' && k !== 'captions' && k !== 'videoDetails') deepPrune(o[k], depth + 1);
    }
  };
  const clean = (data, deep = false) => {
    try {
      if (deep) deepPrune(data, 0);
      else if (Array.isArray(data)) {
        for (const item of data) if (item?.playerResponse || item?.player_response) stripPlayer(item);
      } else stripPlayer(data);
    } catch (_) {}
    return data;
  };

  JSON.parse = function (text, reviver) {
    const data = nativeParse.call(this, text, reviver);
    if (!data || typeof data !== 'object') return data;
    const deep = typeof text === 'string' && (AD_TEXT.test(text) || /"player(?:Response|_response)"\s*:\s*"/.test(text));
    return clean(data, deep);
  };

  const nativeJson = Response.prototype.json;
  Response.prototype.json = function () {
    const api = typeof this.url === 'string' && this.url.includes('/youtubei/');
    return nativeJson.call(this).then((data) => clean(data, api));
  };

  // Watch pages can supply a second player response alongside a very large
  // recommendation feed. Inspect the watch wrappers, not the feed itself.
  const cleanInitial = (data) => {
    clean(data);
    try {
      const contents = data?.contents;
      stripPlayer(contents);
      stripPlayer(contents?.twoColumnWatchNextResults);
      stripPlayer(contents?.singleColumnWatchNextResults);
    } catch (_) {}
    return data;
  };
  for (const name of ['ytInitialPlayerResponse', 'ytInitialData']) {
    let value;
    try {
      Object.defineProperty(window, name, {
        configurable: true,
        get: () => value,
        set: (v) => { value = name === 'ytInitialData' ? cleanInitial(v) : clean(v, true); },
      });
    } catch (_) {}
  }

  // ---- 2. Hide ad slots, promos and the "ad blocker" nag ------------------------------
  const CSS = `
    #masthead-ad, #player-ads, ytd-ad-slot-renderer, ytd-in-feed-ad-layout-renderer,
    ytd-banner-promo-renderer, ytd-statement-banner-renderer, ytd-promoted-sparkles-web-renderer,
    ytd-promoted-video-renderer, ytd-display-ad-renderer, ytd-compact-promoted-video-renderer,
    ytd-action-companion-ad-renderer, ytd-player-legacy-desktop-watch-ads-renderer,
    ytd-engagement-panel-section-list-renderer[target-id="engagement-panel-ads"],
    ytd-rich-item-renderer:has(ytd-ad-slot-renderer), ytd-rich-section-renderer:has(ytd-statement-banner-renderer),
    ytd-merch-shelf-renderer, .ytp-ad-overlay-container, .ytp-ad-image-overlay, .ytp-featured-product,
    ytm-promoted-sparkles-web-renderer, ytm-companion-ad-renderer, ad-slot-renderer,
    ytd-reel-video-renderer:has(.ytd-ad-slot-renderer), ytd-search-pyv-renderer, ytd-player-legacy-desktop-watch-ads-renderer,
    #panels > ytd-engagement-panel-section-list-renderer[target-id="engagement-panel-ads"], .ytd-in-feed-ad-layout-renderer,
    ytd-rich-item-renderer:has(.ytd-ad-slot-renderer), .ytp-ad-player-overlay-layout, .ytp-suggested-action,
    ytd-enforcement-message-view-model, tp-yt-paper-dialog:has(ytd-enforcement-message-view-model)
    { display: none !important; }`;
  const addCss = () => {
    const root = document.head || document.documentElement;
    if (!root) return false;
    if (document.getElementById('__simple_yt')) return true;
    const s = document.createElement('style');
    s.id = '__simple_yt';
    s.textContent = CSS;
    root.appendChild(s);
    return true;
  };
  if (!addCss()) {
    const o = new MutationObserver(() => { if (addCss()) o.disconnect(); });
    o.observe(document, { childList: true, subtree: true });
  }

  // ---- 3. React when the visible player enters or leaves an ad -----------------------
  // No page-wide polling during ordinary playback or while browsing the feed.
  const PLAYER = '#movie_player, .html5-video-player';
  const PREVIEW = '#inline-preview-player, ytd-video-preview, ytm-video-preview, ytd-thumbnail, ytd-moving-thumbnail-renderer';
  const SKIP = '.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button';
  let player = null;
  let content = null;
  let ad = null;
  let retry;
  let queued = false;
  const restore = () => {
    if (!ad) return;
    const { video, mutedByUs, prevRate } = ad;
    ad = null;
    if (mutedByUs && video.muted) video.muted = false;
    if (prevRate && video.playbackRate === 16) video.playbackRate = prevRate;
  };
  const schedule = () => {
    if (queued) return;
    queued = true;
    queueMicrotask(() => { queued = false; tick(); });
  };
  let inBreak = false;
  const transitions = new MutationObserver(() => {
    if (player && player.classList.contains('ad-showing') !== inBreak) schedule();
  });
  const watch = (next) => {
    if (next === player) return;
    transitions.disconnect();
    restore();
    content = null;
    inBreak = false;
    player = next;
    if (player) {
      stopSearch();
      transitions.observe(player, { attributes: true, attributeFilter: ['class'] });
    }
  };
  const pickPlayer = (players) => {
    const shorts = location.pathname.startsWith('/shorts/');
    let main = null, fallback = null;
    for (const p of players) {
      if (!p.isConnected || p.closest(PREVIEW)) continue;
      const reel = p.closest('ytd-reel-video-renderer, ytm-reel-video-renderer');
      if (reel && !shorts) continue;
      if (shorts && !reel && p.closest('ytd-watch-flexy, ytd-watch-grid')) continue;
      if (players.length > 1 && !p.getClientRects().length) continue;
      if (reel?.hasAttribute('is-active')) return p;
      if (shorts ? reel || p.id === 'shorts-player' : p.id === 'movie_player') main ??= p;
      fallback ??= p;
    }
    return main || fallback;
  };
  // The navigation event can precede the player and its first media event.
  // Look only at newly attached elements, once per video navigation at most.
  let searchTimer;
  let searched = false;
  const addedPlayers = new MutationObserver(records => {
    const added = [];
    for (const record of records) {
      for (const node of record.addedNodes) {
        if (node.nodeType !== 1 || !node.isConnected) continue;
        if (node.matches(PLAYER)) added.push(node);
        else if (node.firstElementChild) added.push(...node.querySelectorAll(PLAYER));
      }
    }
    const next = pickPlayer(added);
    if (next) { watch(next); schedule(); }
  });
  const stopSearch = () => {
    addedPlayers.disconnect();
    clearTimeout(searchTimer);
  };
  const discover = () => {
    watch(pickPlayer(document.querySelectorAll(PLAYER)));
    if (player) return schedule();
    if (searched || document.readyState === 'loading') return;
    const path = location.pathname;
    const watchPage = path === '/watch' && /[?&]v=[^&]/.test(location.search);
    if (!watchPage && !/^\/(?:shorts|embed|live)\/[^/]+/.test(path)) return;
    searched = true;
    addedPlayers.observe(document, { childList: true, subtree: true });
    searchTimer = setTimeout(stopSearch, 4000);
  };
  const tick = () => {
    clearTimeout(retry);
    if (!player) return;
    if (!player.isConnected) return discover();
    const video = player.querySelector('video');
    if (ad && ad.video !== video) restore();
    inBreak = player.classList.contains('ad-showing');
    if (!inBreak) {
      restore();
      if (video?.currentSrc && !video.paused && video.readyState >= 2 && video.currentTime > 0) {
        content = { video, src: video.currentSrc, page: location.href };
      }
    } else {
      // The button may precede the video, particularly on a cold first load.
      // Keep a short fallback only during a break, also for late buttons.
      retry = setTimeout(schedule, 150);
      // The cosmetic filter can hide the overlay around an enabled button.
      const buttons = Array.from(player.querySelectorAll(SKIP)).filter(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true');
      const skip = buttons.find(b => b.getClientRects().length) || buttons[0];
      if (skip) {
        skip.click();
        if (!player.classList.contains('ad-showing')) return schedule();
      }
      if (!video || !video.isConnected) return;
      if (!ad) ad = { video, prevRate: video.playbackRate, mutedByUs: !video.muted, sought: '', playing: false };
      if (!video.muted) video.muted = true;
      if (video.playbackRate < 16) {
        try { video.playbackRate = 16; } catch (_) {}
      }
      // Never seek a first video, a different player, or an ad joined to
      // the main stream. A slow seek must not be restarted on each tick.
      const src = video.currentSrc;
      if (content?.video === video && content.page === location.href && src && src !== content.src &&
          ad.sought !== src && !video.seeking && video.readyState >= 1 && Number.isFinite(video.duration) &&
          video.duration > 0 && video.duration < 180 && video.currentTime < video.duration - 0.1) {
        ad.sought = src;
        try { video.currentTime = video.duration; } catch (_) {}
      }
      if (video.paused && !video.ended && !ad.playing) {
        const pending = ad;
        pending.playing = true;
        video.play().catch(() => {}).finally(() => { pending.playing = false; });
      }
    }
    // The nag dialog pauses the video: remove it and resume.
    const nag = document.querySelector('ytd-enforcement-message-view-model');
    if (nag) {
      const dialog = nag.closest('tp-yt-paper-dialog');
      (dialog || nag).remove();
      document.querySelectorAll('tp-yt-iron-overlay-backdrop').forEach((b) => b.remove());
      if (video && video.paused) video.play().catch(() => {});
    }
  };
  for (const type of ['yt-navigate-finish', 'yt-player-updated', 'DOMContentLoaded', 'visibilitychange']) {
    document.addEventListener(type, discover, true);
  }
  const leave = () => {
    stopSearch();
    searched = false;
    clearTimeout(retry);
    watch(null);
  };
  document.addEventListener('yt-navigate-start', leave, true);
  for (const type of ['loadstart', 'loadedmetadata', 'playing', 'pause']) {
    document.addEventListener(type, (event) => {
      if (event.target.tagName !== 'VIDEO') return;
      const owner = event.target.closest(PLAYER);
      if (!owner || owner.closest(PREVIEW)) return;
      if (owner !== player) discover();
      if (owner !== player) return;
      schedule();
      if (type === 'playing') {
        event.target.addEventListener('timeupdate', () => {
          if (owner === player && !inBreak) schedule();
        }, { once: true });
      }
    }, true);
  }
  document.addEventListener('yt-popup-opened', schedule, true);
  window.addEventListener('pageshow', discover);
  window.addEventListener('pagehide', leave);
  discover();
})();
