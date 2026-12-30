/* Overview dashboard, command bar, log viewer and player tools. */
(function () {
    'use strict';
    const social = () => { const n = document.createElement('div'); n.className = 'np-social';
        for (const [text, href, c] of [['▶ YouTube', 'https://www.youtube.com/@mahimxyz', 'yt'], ['Discord', 'https://discord.gg/5tKr4ECx9j', 'dc']])
            n.append(Object.assign(document.createElement('a'), { textContent: text, href, className: c, target: '_blank', rel: 'noopener noreferrer' }));
        return n; };
    if (!window.PterodactylUser) { const n = social(); n.classList.add('np-float'); document.body.append(n); return; }
    const h = (tag, props, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids); return n; };
    const btn = (text, onclick) => h('button', { type: 'button', className: 'nv-btn', textContent: text, onclick });
    const token = () => decodeURIComponent((document.cookie.match(/XSRF-TOKEN=([^;]+)/) || [])[1] || '');
    async function call(url, body) {
        const r = await fetch('/api/client' + url, { method: body ? 'POST' : 'GET', credentials: 'same-origin',
            headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': token() }, body: body && JSON.stringify(body) });
        if (!r.ok) throw new Error('Request failed (' + r.status + ')');
        return r;
    }

    const note = (m) => { const n = h('div', { className: 'nv-toast', textContent: m }); document.body.append(n); setTimeout(() => n.remove(), 3000); };
    const attempt = (p, ok) => p.then(() => note(ok)).catch((e) => note(e.message));
    const power = (id, signal) => call('/servers/' + id + '/power', { signal });
    const backup = (id) => call('/servers/' + id + '/backups', {});
    const tiles = h('div', { className: 'np-tiles' }), graphs = h('div', { className: 'np-tiles' }), rows = h('div', { className: 'np-panel' }), feed = h('div', { className: 'np-panel' });
    const history = { 'CPU %': [], 'Memory GB': [] };
    function graph(label, data) {
        const max = Math.max(...data, 1), box = h('div', { className: 'np-tile np-graph' }, h('small', { textContent: label + ': ' + data[data.length - 1].toFixed(1) + ' (peak ' + max.toFixed(1) + ')' }));
        const pts = data.map((v, i) => (i * 100 / 39) + ',' + (30 - (v / max) * 28)).join(' ');
        box.insertAdjacentHTML('beforeend', '<svg viewBox="0 0 100 31" preserveAspectRatio="none"><polyline points="' + pts + '"/></svg>');
        return box;
    }
    const hour = new Date().getHours();
    const hero = h('div', { className: 'np-panel np-hero' }, h('h2', { textContent: (hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening') + ', ' + window.PterodactylUser.username }),
        h('small', { textContent: 'Follow MahimXYZ for updates and join the Discord for help.' }), social());
    const dash = h('div', { className: 'np-dash' }, hero, tiles, graphs, rows, feed);
    async function refresh() {
        if (!dash.isConnected || document.hidden) return;
        try {
            const list = (await (await call('?per_page=100')).json()).data;
            const stats = await Promise.all(list.map((s) => call('/servers/' + s.attributes.identifier + '/resources')
                .then((r) => r.json()).then((j) => j.attributes).catch(() => null)));
            const live = stats.filter(Boolean);
            const sum = (k) => live.reduce((a, s) => a + s.resources[k], 0);
            const gb = (n) => (n / 1073741824).toFixed(1) + ' GB';
            tiles.replaceChildren(...[['Servers', list.length], ['Online', live.filter((s) => s.current_state === 'running').length],
                ['CPU in use', Math.round(sum('cpu_absolute')) + '%'], ['Memory in use', gb(sum('memory_bytes'))], ['Disk used', gb(sum('disk_bytes'))]]
                .map(([k, v]) => h('div', { className: 'np-tile' }, h('small', { textContent: k }), h('b', { textContent: v }))));
            [['CPU %', sum('cpu_absolute')], ['Memory GB', sum('memory_bytes') / 1073741824]].forEach(([k, v]) => { history[k].push(v); if (history[k].length > 40) history[k].shift(); });
            graphs.replaceChildren(...Object.entries(history).map(([k, v]) => graph(k, v)));
            const all = (label, fn) => btn(label, () => { if (confirm(label + '?')) attempt(Promise.all(list.map((s) => fn(s.attributes.identifier))), label + ': sent'); });
            rows.replaceChildren(h('div', { className: 'np-bar' }, h('b', { textContent: 'Control center' }), all('Start all', (id) => power(id, 'start')), all('Stop all', (id) => power(id, 'stop')), all('Back up all', backup), btn('Announce to all', () => {
                const m = (prompt('Message for all running servers') || '').trim();
                if (m) attempt(Promise.allSettled(list.map((s) => call('/servers/' + s.attributes.identifier + '/command', { command: 'say ' + m }))), 'Announcement sent');
            })),
                ...list.map(({ attributes: a }, i) => {
                    const act = (label, signal) => btn(label, () => { if (signal === 'start' || confirm(label + ' ' + a.name + '?')) attempt(power(a.identifier, signal), label + ' sent'); });
                    return h('div', { className: 'np-bar np-row' }, h('i', { className: 'np-led ' + (stats[i]?.current_state || '') }), h('a', { className: 'np-name', href: '/server/' + a.identifier, textContent: a.name }),
                        h('small', { textContent: stats[i]?.current_state === 'running' ? Math.round(stats[i].resources.cpu_absolute) + '% CPU · ' + Math.round(stats[i].resources.memory_bytes / 1048576) + ' MB · up ' + (stats[i].resources.uptime / 3600000).toFixed(1) + ' h' : 'offline' }),
                        act('Start', 'start'), act('Restart', 'restart'), act('Stop', 'stop'), btn('Backup', () => attempt(backup(a.identifier), 'Backup requested')));
                }));
            const events = (await (await call('/account/activity')).json()).data.slice(0, 6);
            feed.replaceChildren(h('b', { textContent: 'Recent account activity' }), ...events.map(({ attributes: e }) =>
                h('small', { textContent: new Date(e.timestamp).toLocaleString() + '  ·  ' + e.event })));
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

    async function dailyRestart(id) {
        const hour = prompt('Restart every day at which hour? (0-23, server time)', '4');
        if (hour === null || !/^([01]?\d|2[0-3])$/.test(hour.trim())) return;
        try {
            const base = '/servers/' + id + '/schedules';
            const made = await (await call(base, { name: 'Daily restart', minute: '0', hour: hour.trim(), only_when_online: true })).json();
            const tasks = base + '/' + made.attributes.id + '/tasks';
            await call(tasks, { action: 'command', payload: 'say Server restarts in 1 minute', time_offset: 0 });
            await call(tasks, { action: 'power', payload: 'restart', time_offset: 60 });
            alert('Daily restart added. Edit or remove it under Schedules.');
        } catch (e) { alert(e.message); }
    }
    function graph(id) {
        close();
        const points = [];
        const label = h('b', { textContent: 'Loading…' });
        const canvas = h('canvas', { width: 900, height: 300, className: 'np-log' });
        async function load() {
            try {
                const a = (await (await call('/servers/' + id + '/resources')).json()).attributes;
                points.push([a.resources.cpu_absolute, a.resources.memory_bytes / 1048576]);
                if (points.length > 120) points.shift();
                const c = canvas.getContext('2d');
                c.clearRect(0, 0, 900, 300);
                ['#cfae70', '#6fc3df'].forEach((colour, k) => {
                    const max = Math.max(k ? 512 : 100, ...points.map((p) => p[k]));
                    c.strokeStyle = colour; c.lineWidth = 2; c.beginPath();
                    points.forEach((p, i) => c.lineTo(i * (900 / 119), 295 - (p[k] / max) * 285));
                    c.stroke();
                });
                const last = points[points.length - 1];
                label.textContent = 'CPU ' + Math.round(last[0]) + '% (gold) · Memory ' + Math.round(last[1]) + ' MB (blue)';
            } catch (e) { label.textContent = e.message; }
        }
        win = h('div', { className: 'np-win' }, h('div', { className: 'np-bar' }, label, btn('Close', close)), canvas);
        document.body.append(win);
        load(); timer = setInterval(load, 3000);
    }

    const read = async (id, file) => (await call('/servers/' + id + '/files/contents?file=' + encodeURIComponent(file))).text();
    const field = (placeholder, value = '') => h('input', { className: 'np-cmd', placeholder, value });
    function tools(id, send) {
        close();
        const body = h('div', { className: 'np-scroll' });
        const tabs = {
            async Settings() {
                const text = await read(id, '/server.properties');
                const inputs = {};
                const keys = ['motd', 'max-players', 'difficulty', 'gamemode', 'pvp', 'online-mode', 'white-list', 'view-distance', 'simulation-distance', 'spawn-protection', 'allow-flight'];
                body.replaceChildren(...keys.map((k) => h('label', { className: 'np-bar np-row' }, h('span', { className: 'np-name', textContent: k }),
                    (inputs[k] = field('default', (text.match(new RegExp('^' + k + '=(.*)$', 'm')) || [])[1] || '')))),
                    btn('Save (restart to apply)', () => {
                        let out = text;
                        for (const [k, i] of Object.entries(inputs)) {
                            const re = new RegExp('^' + k + '=.*$', 'm'), line = k + '=' + i.value;
                            if (re.test(out)) out = out.replace(re, () => line); else if (i.value) out += '\n' + line;
                        }
                        attempt(fetch('/api/client/servers/' + id + '/files/write?file=%2Fserver.properties', { method: 'POST', headers: { 'Content-Type': 'text/plain', 'X-CSRF-Token': token() }, body: out })
                            .then((r) => { if (!r.ok) throw new Error('Save failed'); }), 'Saved');
                    }));
            },
            Plugins() {
                const q = field('Search Modrinth plugins'), ver = field('Minecraft version, e.g. 1.21.4'), out = h('div', {});
                const get = async (path) => (await fetch('https://api.modrinth.com/v2' + path)).json();
                async function install(p) {
                    let path = '/project/' + p.project_id + '/version?loaders=' + encodeURIComponent('["paper","spigot","bukkit"]');
                    if (ver.value) path += '&game_versions=' + encodeURIComponent(JSON.stringify([ver.value.trim()]));
                    const v = (await get(path))[0];
                    if (!v) throw new Error('No compatible version found');
                    const file = v.files.find((f) => f.primary) || v.files[0];
                    if (!confirm('Install ' + file.filename + ' into /plugins?')) throw new Error('Cancelled');
                    await call('/servers/' + id + '/files/pull', { url: file.url, directory: '/plugins', filename: file.filename });
                }
                const search = async () => {
                    const r = await get('/search?limit=15&facets=' + encodeURIComponent('[["project_type:plugin"]]') + '&query=' + encodeURIComponent(q.value));
                    out.replaceChildren(...r.hits.map((p) => h('div', { className: 'np-bar np-row' }, h('span', { className: 'np-name', textContent: p.title + ': ' + p.description }),
                        btn('Install', () => attempt(install(p), 'Installed. Restart the server.')))));
                };
                q.onkeydown = (e) => { if (e.key === 'Enter') search().catch((x) => note(x.message)); };
                body.replaceChildren(h('div', { className: 'np-bar' }, q, ver), h('small', { textContent: 'Press Enter to search. For Paper, Spigot and Bukkit servers.' }), out);
            },
            World() {
                const name = field('Player name');
                const cmd = (label, c) => btn(label, () => { send(c); note('Sent: ' + c); });
                const forPlayer = (label, c) => btn(label, () => {
                    const n = name.value.trim();
                    if (!/^\w{1,16}$/.test(n)) return note('Enter a valid player name');
                    send(c + ' ' + n); note('Sent: ' + c + ' ' + n);
                });
                body.replaceChildren(h('b', { textContent: 'Time and weather' }), h('div', { className: 'np-bar' }, cmd('Day', 'time set day'), cmd('Night', 'time set night'), cmd('Clear', 'weather clear'), cmd('Rain', 'weather rain'), cmd('Save world', 'save-all')),
                    h('b', { textContent: 'Game rules' }), h('div', { className: 'np-bar' }, cmd('Keep inventory on', 'gamerule keepInventory true'), cmd('Keep inventory off', 'gamerule keepInventory false'), cmd('Peaceful', 'difficulty peaceful'), cmd('Hard', 'difficulty hard')),
                    h('b', { textContent: 'Player actions' }), name, h('div', { className: 'np-bar' }, forPlayer('Whitelist', 'whitelist add'), forPlayer('Op', 'op'), forPlayer('Deop', 'deop'), forPlayer('Unban', 'pardon')));
            },
            async Lists() {
                const parts = await Promise.all([['Operators', 'ops'], ['Whitelist', 'whitelist'], ['Banned', 'banned-players']].map(async ([title, f]) => {
                    let names = [];
                    try { names = JSON.parse(await read(id, '/' + f + '.json')).map((x) => x.name); } catch {}
                    return h('div', { className: 'np-panel' }, h('b', { textContent: title + ' (' + names.length + ')' }), h('small', { textContent: names.join(', ') || 'None found' }));
                }));
                body.replaceChildren(...parts);
            },
            Automation() {
                const time = field('', '04:00'); time.type = 'time';
                async function daily(action) {
                    const [hour, minute] = time.value.split(':');
                    const made = await (await call('/servers/' + id + '/schedules', { name: 'Daily ' + action, minute, hour, day_of_month: '*', month: '*', day_of_week: '*', is_active: true, only_when_online: action === 'restart' })).json();
                    const base = '/servers/' + id + '/schedules/' + made.attributes.id + '/tasks';
                    if (action === 'restart') {
                        await call(base, { action: 'command', payload: 'say Restarting in 60 seconds', time_offset: 0 });
                        await call(base, { action: 'power', payload: 'restart', time_offset: 60 });
                    } else await call(base, { action: 'backup', payload: '', time_offset: 0 });
                }
                body.replaceChildren(h('b', { textContent: 'Run every day at (panel server time)' }), time,
                    btn('Add daily restart', () => attempt(daily('restart'), 'Schedule added')), btn('Add daily backup', () => attempt(daily('backup'), 'Schedule added')),
                    h('b', { textContent: 'Restart now with a warning' }),
                    btn('Restart in 1 minute', () => { send('say Restarting in 60 seconds'); note('Keep this tab open'); setTimeout(() => attempt(power(id, 'restart'), 'Restarting'), 60000); }));
            },
            Notes() {
                const key = 'nova:note:' + id, area = h('textarea', { className: 'np-log', placeholder: 'Notes saved in this browser only' });
                try { area.value = localStorage.getItem(key) || ''; } catch {}
                area.oninput = () => { try { localStorage.setItem(key, area.value); } catch {} };
                body.replaceChildren(area);
            },
        };
        const open = (name) => { body.textContent = 'Loading…'; Promise.resolve(tabs[name]()).catch((e) => { body.textContent = e.message; }); };
        win = h('div', { className: 'np-win' }, h('div', { className: 'np-bar' }, ...Object.keys(tabs).map((n) => btn(n, () => open(n))), btn('Close', close)), body);
        document.body.append(win);
        open('Settings');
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
        dock.prepend(input, btn('Logs & players', () => logs(id, send)), btn('Server tools', () => tools(id, send)), btn('Performance', () => graph(id)),
            btn('Backup now', () => call('/servers/' + id + '/backups', { name: 'Quick backup ' + new Date().toLocaleString() })
                .then(() => alert('Backup started.')).catch((e) => alert(e.message))),
            btn('Daily restart', () => dailyRestart(id)));
    }
    new MutationObserver(enhance).observe(document.body, { childList: true, subtree: true });
    enhance();
})();
