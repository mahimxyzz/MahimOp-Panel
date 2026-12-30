/* NovaPanel add-on: hides the three main-page boxes and restyles YouTube/Discord buttons. */
(function () {
    var css = '.nv-hide{display:none!important}' +
        '.nv-social{display:inline-flex!important;align-items:center;justify-content:center;gap:8px;min-height:42px;padding:0 22px!important;' +
        'border-radius:999px!important;border:1px solid rgba(255,255,255,.14)!important;color:#fff!important;font-weight:600;letter-spacing:.01em;text-decoration:none!important;' +
        'box-shadow:inset 0 1px 0 rgba(255,255,255,.12);transition:border-color .2s,filter .2s}' +
        '.nv-social:hover{filter:brightness(1.18);border-color:rgba(232,205,140,.75)!important}' +
        '.nv-social:focus-visible{outline:2px solid #e8cd8c;outline-offset:3px}' +
        '.nv-yt{background:linear-gradient(180deg,#8f1d24,#561016)!important}' +
        '.nv-dc{background:linear-gradient(180deg,#434b9e,#282d66)!important}';
    var style = document.createElement('style');
    style.textContent = css;
    document.head.appendChild(style);

    function leaf(text) {
        var all = document.body.querySelectorAll('*');
        for (var i = 0; i < all.length; i++) {
            if (!all[i].children.length && all[i].textContent.trim() === text) return all[i];
        }
    }
    function hide(el) {
        if (el && el !== document.body && el.id !== 'app') el.classList.add('nv-hide');
    }
    /* Climb from a heading to the first bordered box around it. */
    function box(el) {
        while (el && el !== document.body) {
            if (parseFloat(getComputedStyle(el).borderTopWidth) > 0 && el.tagName !== 'BUTTON') return el;
            el = el.parentElement;
        }
    }
    function apply() {
        document.querySelectorAll('a, button').forEach(function (b) {
            var key = (b.getAttribute('href') || '') + ' ' + b.textContent;
            if (/youtu\.?be/i.test(key)) b.classList.add('nv-social', 'nv-yt');
            else if (/discord(\.gg|\.com)?/i.test(key)) b.classList.add('nv-social', 'nv-dc');
        });
        if (location.pathname !== '/') return;
        var stats = leaf('CPU in use');
        while (stats && !(/Servers/.test(stats.textContent) && /Disk used/.test(stats.textContent))) stats = stats.parentElement;
        hide(stats);
        ['Control center', 'Recent account activity'].forEach(function (title) {
            var h = leaf(title);
            if (h) hide(box(h));
        });
        var junk = leaf('undefinedundefined');
        if (junk) hide(junk);
    }
    var queued = false;
    new MutationObserver(function () {
        if (queued) return;
        queued = true;
        requestAnimationFrame(function () { queued = false; apply(); });
    }).observe(document.body, { childList: true, subtree: true });
    apply();
})();
