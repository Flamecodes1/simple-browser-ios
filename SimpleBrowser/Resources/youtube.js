(() => {
  const host = location.hostname;
  if (!/(^|\.)(youtube|youtube-nocookie)\.com$/.test(host)) return;
  if (window.__simpleYt) return;
  Object.defineProperty(window, '__simpleYt', { value: true });

  // ---- 1. Remove the ad schedule from player data -------------------------------------
  const AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams', 'adBreakParams', 'adClientParams'];
  const AD_TEXT = /"(adPlacements|adSlots|playerAds|adBreakHeartbeatParams|adClientParams)"/;
  // Shallow prune of the player response (cheap, used for every parsed object).
  const prune = (o) => {
    try {
      if (!o || typeof o !== 'object') return o;
      for (const k of AD_KEYS) if (k in o) delete o[k];
      if (o.playerResponse && typeof o.playerResponse === 'object') prune(o.playerResponse);
      if (Array.isArray(o)) for (const x of o) if (x && x.playerResponse) prune(x.playerResponse);
    } catch (_) {}
    return o;
  };
  // Deep prune (Shorts feed entries, next/browse responses); only when the text contains ad keys.
  const deepPrune = (o, depth) => {
    if (!o || typeof o !== 'object' || depth > 12) return;
    if (Array.isArray(o)) {
      for (let i = o.length - 1; i >= 0; i--) {
        const x = o[i];
        // Feed slots that are nothing but an ad: drop them entirely.
        if (x && typeof x === 'object' && (x.adSlotRenderer || (x.richItemRenderer && x.richItemRenderer.content && x.richItemRenderer.content.adSlotRenderer))) {
          o.splice(i, 1);
        } else deepPrune(x, depth + 1);
      }
      return;
    }
    for (const k of Object.keys(o)) {
      if (AD_KEYS.includes(k)) delete o[k];
      else deepPrune(o[k], depth + 1);
    }
  };
  const hasAds = (o) =>
    o && typeof o === 'object' &&
    (AD_KEYS.some((k) => k in o) || (o.playerResponse && typeof o.playerResponse === 'object') || Array.isArray(o));

  const nativeParse = JSON.parse;
  JSON.parse = function (text, reviver) {
    const r = nativeParse.call(this, text, reviver);
    try {
      if (typeof text === 'string' && text.length > 64 && AD_TEXT.test(text)) deepPrune(r, 0);
    } catch (_) {}
    return hasAds(r) ? prune(r) : r;
  };

  const nativeJson = Response.prototype.json;
  Response.prototype.json = function () {
    const api = typeof this.url === 'string' && this.url.includes('/youtubei/');
    return nativeJson.call(this).then((r) => {
      try { if (api) deepPrune(r, 0); else prune(r); } catch (_) {}
      return r;
    });
  };

  for (const name of ['ytInitialPlayerResponse', 'ytInitialData']) {
    let value;
    try {
      Object.defineProperty(window, name, {
        configurable: true,
        get: () => value,
        set: (v) => { value = prune(v); },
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

  // ---- 3. Fallback: skip any ad that still plays --------------------------------------
  let mutedByUs = false;
  const tick = () => {
    const player = document.querySelector('#movie_player, .html5-video-player');
    const video = player && player.querySelector('video');
    if (player && video && player.classList.contains('ad-showing')) {
      if (!video.muted) { video.muted = true; mutedByUs = true; }
      // Fast-forward the ad. Only jump to the end for short clips (an ad), never for a long
      // stream – with server-stitched ads that would skip the actual video.
      if (video.playbackRate < 16) { try { video.playbackRate = 16; } catch (_) {} }
      if (isFinite(video.duration) && video.duration > 0 && video.duration < 180 && video.currentTime < video.duration - 0.1) {
        video.currentTime = video.duration;
      }
      const skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-container button');
      if (skip) skip.click();
      if (video.paused) video.play().catch(() => {});
    } else if (video && mutedByUs) {
      video.muted = false;
      mutedByUs = false;
      if (video.playbackRate === 16) video.playbackRate = 1;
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
  setInterval(tick, 250);
})();
