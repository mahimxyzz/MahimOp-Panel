/* Overview dashboard, command bar, log viewer and player tools. */
(function () {
    'use strict';
    if (!window.PterodactylUser) return;
    const h = (tag, props, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids); return n; };
    const btn = (text, onclick) => h('button', { type: 'button', className: 'nv-btn', textContent: text, onclick });
    const token = () => decodeURIComponent((document.cookie.match(/XSRF-TOKEN=([^;]+)/) || [])[1] || '');
    async function call(url, body) {
        const r = await fetch('/api/client' + url, { method: body ? 'POST' : 'GET', credentials: 'same-origin',
            headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': token() }, body: body && JSON.stringify(body) });
        if (!r.ok) throw new Error('Request failed (' + r.status + ')');
        return r;
    }

    const dash = h('div', { className: 'np-dash' });
    async function refresh() {
        if (!dash.isConnected || document.hidden) return;
        try {
            const list = (await (await call('?per_page=100')).json()).data;
            const stats = await Promise.all(list.map((s) => call('/servers/' + s.attributes.identifier + '/resources')
                .then((r) => r.json()).then((j) => j.attributes).catch(() => null)));
            const live = stats.filter(Boolean);
            const sum = (k) => live.reduce((a, s) => a + s.resources[k], 0);
            const gb = (n) => (n / 1073741824).toFixed(1) + ' GB';
            dash.replaceChildren(...[['Servers', list.length], ['Online', live.filter((s) => s.current_state === 'running').length],
                ['CPU in use', Math.round(sum('cpu_absolute')) + '%'], ['Memory in use', gb(sum('memory_bytes'))], ['Disk used', gb(sum('disk_bytes'))]]
                .map(([k, v]) => h('div', { className: 'np-tile' }, h('small', { textContent: k }), h('b', { textContent: v }))));
        } catch (e) { dash.textContent = 'Overview unavailable: ' + e.message; }
    }
    setInterval(refresh, 15000);

    const COMMANDS = ['list', 'say ', 'save-all', 'stop', 'op ', 'deop ', 'kick ', 'ban ', 'pardon ', 'whitelist add ', 'whitelist remove ',
        'gamemode survival ', 'gamemode creative ', 'time set day', 'weather clear', 'tp ', 'give ', 'difficulty ', 'gamerule keepInventory true'];
    document.body.append(h('datalist', { id: 'np-commands' }, ...COMMANDS.map((c) => h('option', { value: c }))));

    let win, timer;
    const close = () => { clearInterval(timer); if (win) win.remove(); win = null; };
    function logs(id, send) {
        close();
        let text = '';
        const pre = h('pre', { className: 'np-log' });
        const find = h('input', { className: 'np-cmd', placeholder: 'Filter lines', oninput: () => draw() });
        const level = h('select', { className: 'nv-btn', onchange: () => draw() }, ...['All', 'Warnings', 'Errors'].map((t) => h('option', { textContent: t })));
        const players = h('div', { className: 'np-bar' });
        function draw() {
            const bottom = pre.scrollHeight - pre.scrollTop - pre.clientHeight < 40;
            const lines = text.split('\n').slice(-1500).map((l) => [l, /ERROR|FATAL|Exception/.test(l) ? 'e' : /WARN/.test(l) ? 'w' : ''])
                .filter(([l, c]) => l.toLowerCase().includes(find.value.toLowerCase()) && (level.value === 'All' || c === 'e' || (c === 'w' && level.value === 'Warnings')));
            pre.replaceChildren(...lines.map(([l, c]) => h('div', { className: c, textContent: l })));
            if (bottom) pre.scrollTop = pre.scrollHeight;
        }
        async function load() {
            try { text = await (await call('/servers/' + id + '/files/contents?file=' + encodeURIComponent('/logs/latest.log'))).text(); }
            catch (e) { text = 'No log yet. Start the server first. ' + e.message; }
            // Anchored to the log prefix so chat messages cannot fake a join.
            const on = new Set();
            for (const m of text.matchAll(/^\[[^\]]*\](?: \[[^\]]*\])?: (\w{1,16}) (joined|left) the game\r?$/gm)) on[m[2] === 'joined' ? 'add' : 'delete'](m[1]);
            players.replaceChildren(h('b', { textContent: 'Players online: ' + on.size }), ...[...on].map((p) => h('span', { className: 'np-bar' }, p,
                ...['kick', 'op', 'ban'].map((a) => btn(a, () => { if (confirm(a + ' ' + p + '?')) send(a + ' ' + p); })))));
            draw();
        }
        win = h('div', { className: 'np-win' }, h('div', { className: 'np-bar' }, find, level, btn('Download', () => {
            const a = h('a', { href: URL.createObjectURL(new Blob([text])), download: 'latest.log' }); a.click(); URL.revokeObjectURL(a.href);
        }), btn('Close', close)), players, pre);
        document.body.append(win);
        load(); timer = setInterval(load, 4000);
    }

    function enhance() {
        const card = document.querySelector('a[class*="ServerRow__StatusIndicatorBox"]');
        if (location.pathname === '/' && card && dash.parentElement !== card.parentElement) { card.parentElement.prepend(dash); refresh(); }
        const m = location.pathname.match(/^\/server\/([^/]+)\/?$/);
        if (!m) { if (win) close(); return; }
        const dock = document.querySelector('.nv-dock');
        if (!dock || dock.querySelector('.np-cmd')) return;
        const id = m[1], past = [];
        let at = 0;
        const send = (command) => call('/servers/' + id + '/command', { command }).catch((e) => alert(e.message));
        const input = h('input', { className: 'np-cmd', placeholder: 'Command (suggestions + ↑ history)', onkeydown: (e) => {
            if (e.key === 'Enter' && input.value.trim()) { past.push(input.value); at = past.length; send(input.value.trim()); input.value = ''; }
            else if ((e.key === 'ArrowUp' || e.key === 'ArrowDown') && past.length) {
                e.preventDefault(); at = Math.max(0, Math.min(past.length, at + (e.key === 'ArrowUp' ? -1 : 1))); input.value = past[at] || '';
            }
        } });
        input.setAttribute('list', 'np-commands');
        dock.prepend(input, btn('Logs & players', () => logs(id, send)));
    }
    new MutationObserver(enhance).observe(document.body, { childList: true, subtree: true });
    enhance();
})();
