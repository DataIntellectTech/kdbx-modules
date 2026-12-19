// Edit: the policy's files, each in an editor made for it - grants and the other tables as grids of
// typed cells, settings as a page of switches and limits, groups as a board - with the text a click
// away. Every change is checked as it is made (the problem marked on its row); Preview says what it
// changes for whom and which tests it breaks; Apply tries it in this session; Save writes the files.
// defs.q, the q the filters call, is edited as q - and checked in a q of its own, not this page's
// process, since loading it runs it

import { api, esc, icon, toast, debounce, hq } from '../lib.js';
import { parseDoc, serialize, rowsOf, col, closePop } from './grid.js';
import { GRID_SPECS, colourGrids, renderGrid, renderConfig, renderMembers, renderFunctions } from './editors.js';
import { markGrid } from './grid.js';

const FILES = ['grants.csv', 'members.csv', 'gateways.csv', 'tables.csv', 'schema.csv', 'config.csv', 'functions.csv', 'defs.q', 'terms.csv', 'tests.csv'];
const RAIL = [['Who reads what', ['grants.csv', 'members.csv', 'gateways.csv']], ['The data', ['tables.csv', 'schema.csv']],
  ['Rules', ['config.csv', 'functions.csv', 'defs.q']], ['Beside the policy', ['terms.csv', 'tests.csv']]];
const FALLBACK = {
  'grants.csv': 'entity,tbl,columns,filter', 'members.csv': 'user,entity', 'tables.csv': 'tbl,partition,mingroup,description',
  'schema.csv': 'tbl,col,typ,att,bytes,description', 'config.csv': 'setting,value', 'gateways.csv': 'login,users', 'functions.csv': 'action,name',
  'terms.csv': 'term,meaning,formula,q,tables,caveat,params,example', 'tests.csv': 'user,query,expect,value,note', 'defs.q': '',
};
const TITLE = {
  'grants.csv': ['Grants', 'who reads which columns of which table, and which rows'],
  'members.csv': ['Groups', 'users in groups, and groups in groups'],
  'gateways.csv': ['Gateways', 'logins trusted to run a query as a named user'],
  'tables.csv': ['Tables', 'the tables the policy knows, and how each is partitioned'],
  'schema.csv': ['Schema', 'columns of tables not loaded here, their measured bytes and what they mean'],
  'config.csv': ['Settings', 'limits and checks for the whole policy'],
  'functions.csv': ['Functions', 'the whitelist of q functions a query may call'],
  'terms.csv': ['Terms', 'the business\'s own words: what each means, how it is computed'],
  'tests.csv': ['Tests', 'what the policy must mean, a query at a time'],
  'defs.q': ['Lookups', 'the q the filters and the clock call, loaded before the CSVs'],
};
const ICON = { 'grants.csv': 'key', 'members.csv': 'group', 'gateways.csv': 'arrow', 'tables.csv': 'table', 'schema.csv': 'column',
  'config.csv': 'gear', 'functions.csv': 'fn', 'defs.q': 'code', 'terms.csv': 'terms', 'tests.csv': 'tests' };
const QF = 'defs.q';

// the names a defs.q defines at the start of a line, with the line, and what each looks like
export function defsIn(text) {
  const out = [];
  String(text || '').split('\n').forEach((l, i) => {
    const m = /^([A-Za-z][\w.]*)\s*::?(.*)$/.exec(l);
    if (!m) return;
    const rhs = m[2].trim();
    out.push({ name: m[1], line: i + 1, kind: rhs.startsWith('{') ? 'fn' : rhs.startsWith('([') ? 'table' : 'value' });
  });
  return out;
}

export function render(el, ctx) {
  const M = ctx.M, ov = M.ov;
  const meta = ov.editmeta || {};
  const HEAD = f => (meta.headers && meta.headers[f]) || FALLBACK[f];
  const editq = !!ov.editq;
  if (!editq && ctx.S.drafts) delete ctx.S.drafts[QF];
  const disk = M.diskFiles || M.files;
  const orig = f => disk[f] ? disk[f].join('\n') + '\n' : '';
  const cur = f => ctx.S.drafts[f] ?? (M.files[f] ? M.files[f].join('\n') + '\n' : '');
  const blank = f => HEAD(f) ? HEAD(f) + '\n' : '';
  const texts = Object.fromEntries(FILES.map(f => [f, cur(f) || blank(f)]));
  const docs = {};
  const doc = f => (docs[f] ||= parseDoc(texts[f], HEAD(f)));
  const modes = (ctx.S.editModes ||= {});
  const state = (ctx.S.editState ||= {});
  let file = ctx.S.params.file && FILES.includes(ctx.S.params.file) ? ctx.S.params.file : 'grants.csv';
  let probs = {};      // file -> Map line -> message
  let general = [];    // problems with no line
  let checking = false, lastPreview = null, find = '';
  colourGrids(M.color);

  const setProblems = ps => {
    probs = {}; general = [];
    for (const p of ps || []) {
      const f = String(p.file || '');
      if (!p.line || !f) { general.push(p); continue; }
      const m = (probs[f] ||= new Map());
      m.set(p.line, m.has(p.line) ? m.get(p.line) + '; ' + p.error : p.error);
    }
  };
  setProblems((ov.problems || []).concat(ov.testproblems || []));
  const nprob = () => Object.values(probs).reduce((a, m) => a + m.size, 0) + general.length;

  el.innerHTML = `<div class="ed">
    <div class="ed-head">
      <div class="ed-title"><h1>Edit the policy</h1><span class="mono faint" title="${esc(ov.dir || '')}">${esc(ov.dir || 'no directory')}</span></div>
      <div class="ed-status" id="status"></div>
      <div class="ed-actions"><span class="ed-nchg" id="nchg"></span>
        <button class="btn" id="preview" title="What it changes for whom, and which tests it breaks">${icon('compare')}Preview</button>
        <button class="btn" id="apply" title="Use the edit in every view of this session">${icon('play')}Apply</button>
        <button class="btn primary" id="save">${icon('check')}Save to files</button></div>
    </div>
    <div class="ed-body">
      <nav class="ed-rail" id="rail"></nav>
      <section class="ed-main">
        <div class="ed-bar"><div class="ed-ft"><span class="ed-fi">${icon('files')}</span><div><b id="ft"></b><span id="fa"></span></div></div>
          <span class="spacer"></span>
          <label class="ed-find" id="findw">${icon('lens')}<input id="find" placeholder="filter rows" spellcheck="false"></label>
          <span id="fextra"></span>
          <div class="gseg ed-mode" id="mode"><button type="button" data-m="table">${icon('matrix')}Table</button><button type="button" data-m="text">${icon('code')}Text</button></div>
          <button class="btn btn-sm ghost" id="revert" title="Put this file back as the files have it">revert</button></div>
        <div class="ed-pane" id="pane"></div>
      </section>
      <aside class="ed-out" id="out"></aside>
    </div>
  </div>`;
  const $ = s => el.querySelector(s);
  const pane = $('#pane');

  // ------------------------------------------------------------ what the cells offer
  function lists() {
    const g = doc('grants.csv'), m = doc('members.csv'), t = doc('tables.csv'), sc = doc('schema.csv');
    const mrows = rowsOf(m).map(([l]) => l.cells), grows = rowsOf(g).map(([l]) => l.cells);
    const groups = [...new Set([...mrows.map(c => c[1]), ...grows.map(c => c[0]).filter(e => !(M.users || []).includes(e) && !mrows.some(c => c[0] === e && !mrows.some(d => d[1] === e)))])].filter(Boolean);
    const users = [...new Set([...(M.users || []), ...mrows.map(c => c[0]).filter(u => !groups.includes(u))])].filter(Boolean).sort();
    const dbt = (ov.db || []).map(x => x.tbl);
    const tables = [...new Set([...rowsOf(t).map(([l]) => l.cells[0]), ...dbt])].filter(Boolean).sort();
    const db = Object.fromEntries((ov.db || []).map(x => [x.tbl, x]));
    const scRows = rowsOf(sc).map(([l]) => l.cells);
    // as qsp reads a table: the one loaded in this process if there is one, else schema.csv's rows
    const colsOf = tb => db[tb] ? db[tb].columns : [...new Set(scRows.filter(c => c[0] === tb).map(c => c[1]))];
    const typesOf = tb => {
      const o = {}, d = db[tb];
      if (d && d.types) d.columns.forEach((c, i) => { o[c] = String(d.types[i] ?? ''); });
      else scRows.filter(c => c[0] === tb).forEach(c => { o[c[1]] = c[2]; });
      return o;
    };
    return {
      users, groups, entities: [...new Set([...groups, ...users])], tables, dbTables: dbt, colsOf, typesOf,
      grantsOf: e => [...new Set(grows.filter(c => c[0] === e).map(c => c[1]))],
      defs: (ov.sources?.defs || []).map(d => d.name),
    };
  }

  // ------------------------------------------------------------ the file's editor
  const changed = () => Object.fromEntries(FILES.filter(f => texts[f] !== orig(f) && !(!orig(f) && texts[f].trim() === blank(f).trim())).map(f => [f, texts[f]]));
  const recheck = debounce(check, 650), recheckq = debounce(check, 1100);
  function onEdit(structural) {
    if (docs[file]) texts[file] = serialize(docs[file]);
    ctx.S.drafts = changed();
    if (ctx.badge) ctx.badge();
    rail(); head();
    checking = true; status();
    (file === QF ? recheckq : recheck)();
  }
  const edCtx = () => ({ doc: doc(file), meta, problems: probs[file] || new Map(), lists: lists(), color: M.color, state, changed: onEdit });
  let gridHost = null, gridSpec = null, gridCtx = null;
  function show(line) {
    closePop();
    const mode = modes[file] || 'table';
    const [t, about] = TITLE[file];
    $('#ft').textContent = t; $('#fa').textContent = `${file} · ${about}`;
    $('.ed-fi').innerHTML = icon(ICON[file]);
    $('#mode').querySelectorAll('button').forEach(b => b.classList.toggle('on', b.dataset.m === mode));
    const isGrid = mode === 'table' && GRID_SPECS[file];
    $('#mode').hidden = file === QF;
    $('#findw').hidden = !(isGrid || (mode === 'table' && file === 'functions.csv'));
    $('#find').value = find;
    const drift = (ov.drift || []).length;
    $('#fextra').innerHTML = file === 'schema.csv' && (drift || (ov.db || []).length)
      ? `<button class="btn btn-sm" id="sync-sc">${icon('sync')}${drift ? `sync (${drift} drift)` : 'refresh from loaded tables'}</button>` : '';
    const sb = $('#sync-sc');
    if (sb) sb.onclick = async () => {
      try {
        const r = await api('syncschema', { save: false });
        texts['schema.csv'] = (r.lines || []).join('\n') + '\n'; delete docs['schema.csv'];
        onEdit(true); show(); toast('schema.csv refreshed from the loaded tables');
      } catch (e) { toast(e.message, true); }
    };
    gridHost = null;
    pane.className = `ed-pane f-${file.replace(/\.(csv|q)$/, '')} m-${file === QF ? 'q' : mode}`;
    if (file === QF) return qMode(line);
    if (mode === 'text') return textMode(line);
    const x = edCtx();
    pane.innerHTML = '<div class="ed-ed"></div>';
    const host = pane.firstChild;
    if (GRID_SPECS[file]) {
      host.dataset.find = find;
      gridHost = host; gridSpec = GRID_SPECS[file]; gridCtx = x;
      renderGrid(host, gridSpec, x);
    } else if (file === 'config.csv') renderConfig(host, x);
    else if (file === 'members.csv') renderMembers(host, x);
    else if (file === 'functions.csv') {
      const r = renderFunctions(host, x);
      gridHost = r.grid; gridSpec = r.spec; gridCtx = r.ctx;
      r.grid.dataset.find = find;
      renderGrid(gridHost, gridSpec, gridCtx);
    }
    if (line) {
      const r = pane.querySelector(`[data-i="${line - 1}"]`) || pane.querySelector(`.cfg-item.bad, .mchip.bad`);
      if (r) { r.scrollIntoView({ block: 'center' }); r.classList.add('flash'); setTimeout(() => r.classList.remove('flash'), 1400); }
    }
  }
  // the file as text, for what no grid shows - comments, order, a paste from a spreadsheet
  function textMode(line) {
    pane.innerHTML = `<div class="ta-wrap ed-ta"><div class="ta-gut" id="gut"></div><textarea id="ta" spellcheck="false"></textarea></div>`;
    const ta = $('#ta'), gut = $('#gut');
    const gutter = () => {
      const n = ta.value.split('\n').length, b = probs[file] || new Map();
      gut.innerHTML = Array.from({ length: n }, (_, i) => `<div class="${b.has(i + 1) ? 'bad' : ''}" ${b.has(i + 1) ? `data-tip="${esc(b.get(i + 1))}"` : ''}>${i + 1}</div>`).join('');
      gut.scrollTop = ta.scrollTop;
    };
    ta.value = texts[file];
    gutter();
    ta.addEventListener('input', () => { texts[file] = ta.value; delete docs[file]; gutter(); onEdit(false); });
    ta.addEventListener('scroll', () => { gut.scrollTop = ta.scrollTop; });
    if (line) { ta.scrollTop = Math.max(0, (line - 5) * 21.25); }
    textMode.gutter = gutter;
  }

  // defs.q: q, coloured as it is typed, beside the names it defines and what in the policy calls
  // each. Read only unless the admin UI was started to allow it - loading it runs it
  function qMode(line) {
    pane.innerHTML = `${editq ? '' : `<div class="dq-lock">${icon('lock')}<div><b>Read only here.</b> Loading defs.q runs it as q in this process, and this admin UI was started without
        <span class="mono">editq</span> (off by default with <span class="mono">\`public</span>). Edit the file, and review it with the grants that call it.</div></div>`}
      <div class="dq"><div class="dq-code ta-wrap"><div class="ta-gut" id="gut"></div>
        <div class="dq-ed"><div class="dq-layer" id="layer"><div id="marks"></div><pre aria-hidden="true" id="hl"></pre></div><textarea id="ta" spellcheck="false" ${editq ? '' : 'readonly'} placeholder="${editq ? '/ the lookups the filters call, e.g.\ncoverage:([]user:`a`b;region:`NA`EMEA);\nregionsof:{[u] :exec region from coverage where user=u;};' : ''}"></textarea></div></div>
        <aside class="dq-side" id="dqside"></aside></div>`;
    const ta = $('#ta'), gut = $('#gut'), hl = $('#hl'), layer = $('#layer');
    const paint = () => { hl.innerHTML = hq(ta.value) + '\n'; sync(); };
    const sync = () => { layer.style.transform = `translate(${-ta.scrollLeft}px,${-ta.scrollTop}px)`; gut.scrollTop = ta.scrollTop; };
    const gutter = () => {
      const n = ta.value.split('\n').length, b = probs[QF] || new Map();
      $('#marks').innerHTML = [...b.keys()].filter(l => l <= n).map(l => `<div class="dq-bad" style="top:${12 + (l - 1) * 21.25}px"></div>`).join('');
      gut.innerHTML = Array.from({ length: n }, (_, i) => `<div class="${b.has(i + 1) ? 'bad' : ''}" ${b.has(i + 1) ? `data-tip="${esc(b.get(i + 1))}"` : ''}>${i + 1}</div>`).join('');
      gut.scrollTop = ta.scrollTop;
    };
    ta.value = texts[QF];
    paint(); gutter(); side();
    ta.addEventListener('input', () => { texts[QF] = ta.value; paint(); gutter(); side(); onEdit(false); });
    ta.addEventListener('scroll', sync);
    // a q script goes on over lines that start with a space: Tab indents rather than leaving
    ta.addEventListener('keydown', e => {
      if (e.key !== 'Tab' || ta.readOnly || e.shiftKey) return;
      e.preventDefault();
      const a = ta.selectionStart;
      ta.setRangeText('  ', a, ta.selectionEnd, 'end');
      ta.dispatchEvent(new Event('input'));
    });
    const goLine = n => {
      const ls = ta.value.split('\n'), at = ls.slice(0, n - 1).reduce((a, l) => a + l.length + 1, 0);
      ta.focus(); ta.setSelectionRange(at, at + (ls[n - 1] || '').length);
      ta.scrollTop = Math.max(0, (n - 4) * 21.25);
    };
    $('#dqside').onclick = e => {
      const g = e.target.closest('[data-goto]'); if (g) { e.stopPropagation(); return goto(g.dataset.goto); }
      const d = e.target.closest('[data-line]'); if (d) goLine(Number(d.dataset.line));
    };
    if (line) goLine(line);
    qMode.gutter = gutter;
  }
  // what defs.q defines, and what in the policy calls each name
  function side() {
    const el2 = $('#dqside'); if (!el2) return;
    const ds = defsIn(texts[QF]);
    const word = n => new RegExp(`(^|[^\\w.\`])${n.replace(/\./g, '\\.')}(?![\\w])`);
    const g = doc('grants.csv'), fi = col(g, 'filter');
    const grows = rowsOf(g).map(([l, i]) => ({ e: l.cells[0], t: l.cells[1], f: l.cells[fi] || '', line: i + 1 }));
    const crow = rowsOf(doc('config.csv')).map(([l, i]) => ({ k: l.cells[0], v: l.cells[1] || '', line: i + 1 }));
    const frow = rowsOf(doc('functions.csv')).map(([l, i]) => ({ a: l.cells[0], n: l.cells[1] || '', line: i + 1 }));
    const uses = n => [
      ...grows.filter(r => word(n).test(r.f)).map(r => ({ to: `grants.csv:${r.line}`, txt: `${r.e} · ${r.t}` })),
      ...crow.filter(r => r.v === 'fn:' + n || (r.v.startsWith('fn:') && r.v.slice(3) === n)).map(r => ({ to: `config.csv:${r.line}`, txt: r.k })),
      ...frow.filter(r => r.n === n).map(r => ({ to: `functions.csv:${r.line}`, txt: `${r.a} in functions` })),
      ...ds.filter(d => d.name !== n && d.kind === 'fn').filter(d => {
        const body = texts[QF].split('\n').slice(d.line - 1, (ds.find(x => x.line > d.line) || { line: 1e9 }).line - 1).join('\n');
        return word(n).test(body.replace(/^[^:]*:/, ''));
      }).map(d => ({ line: d.line, txt: d.name })),
    ];
    const used = ds.map(d => ({ ...d, uses: uses(d.name) }));
    const unused = used.filter(d => !d.uses.length).length;
    el2.innerHTML = `<div class="dq-h">Defines <span class="faint">${ds.length}</span></div>
      ${ds.length ? `<div class="dq-list">${used.map(d => `<div class="dq-def" data-line="${d.line}" title="line ${d.line}">
        <div class="dq-n"><span class="dq-k k-${d.kind}">${d.kind === 'fn' ? 'ƒ' : d.kind === 'table' ? icon('table') : '='}</span><span class="mono">${esc(d.name)}</span><span class="faint small">${d.line}</span></div>
        ${d.uses.length ? `<div class="dq-u">${d.uses.map(u => u.to ? `<button type="button" class="dq-c" data-goto="${esc(u.to)}">${esc(u.txt)}</button>`
          : `<button type="button" class="dq-c in" data-line="${u.line}">${esc(u.txt)}</button>`).join('')}</div>`
          : `<div class="dq-u"><span class="faint small">${d.kind === 'fn' ? 'nothing in the policy calls it' : 'not named by the policy'}</span></div>`}</div>`).join('')}</div>`
        : `<p class="faint small">Nothing yet. A filter calls a function here by name, with a group or <span class="mono">qsp.USER</span>: <span class="mono">clientId in clientsof\`desk1</span>.</p>`}
      <div class="dq-note">${icon('check')}<span>${editq ? 'Checked in a q of its own as you type - given empty copies of the tables loaded here. Preview, Apply and Save load it here only once that q has answered.' : 'Loaded with the policy, before the CSVs, everywhere the policy is loaded.'}</span></div>
      ${unused && ds.length ? `<div class="faint small" style="margin-top:6px">${unused} name${unused === 1 ? '' : 's'} nothing above calls - a helper, or left over</div>` : ''}`;
  }

  // ------------------------------------------------------------ the rail, the head, the status
  function rail() {
    const ch = changed();
    const meta1 = f => {
      if (f === QF) { const n = defsIn(texts[f]).length; return editq ? (n ? `${n} names` : (orig(f) ? 'empty' : 'new')) : 'read only'; }
      const d = doc(f), n = rowsOf(d).length;
      if (f === 'config.csv') { const k = n; return k ? `${k} set` : 'defaults'; }
      if (f === 'members.csv') return `${new Set(rowsOf(d).map(([l]) => l.cells[1])).size} groups`;
      return n ? String(n) : (orig(f) ? 'empty' : 'new');
    };
    $('#rail').innerHTML = RAIL.map(([g, fs]) => `<div class="er-g">${esc(g)}</div>` + fs.map(f => {
      const p = (probs[f] || new Map()).size;
      return `<button type="button" class="er-f ${f === file ? 'on' : ''}" data-f="${f}">${icon(ICON[f])}<span class="er-n">${esc(TITLE[f][0])}</span>
        ${p ? `<span class="er-p">${p}</span>` : `<span class="er-m">${esc(meta1(f))}</span>`}${ch[f] !== undefined ? '<span class="er-d" title="changed"></span>' : ''}</button>`;
    }).join('')).join('') + `<div class="er-foot">${icon('files')}<span>Every edit is a line of a policy file: review and commit the files.</span></div>`;
  }
  function head() {
    const n = Object.keys(changed()).length;
    $('#nchg').innerHTML = n ? `<b>${n}</b> file${n === 1 ? '' : 's'} changed` : '<span class="faint">no changes</span>';
  }
  function status() {
    const n = nprob();
    $('#status').innerHTML = checking ? `<span class="es checking"><span class="spin"></span>${changed()[QF] !== undefined ? 'checking in its own q' : 'checking'}</span>`
      : n ? `<span class="es bad" data-goto-first="1">${n} problem${n === 1 ? '' : 's'}</span>`
      : ov.state === 'none' ? '' : `<span class="es ok">${icon('check')}loads</span>`;
    out();
  }
  async function check() {
    const files = changed();
    try {
      const ps = await api('check', { files });
      setProblems(ps);
    } catch (e) { setProblems([{ file: '', line: 0, error: e.message }]); }
    checking = false;
    rail(); status();
    const p = probs[file] || new Map();
    if (gridHost && gridHost.isConnected) { gridCtx.problems = p; markGrid(gridHost, p); }
    else if (file === QF && qMode.gutter) qMode.gutter();
    else if ((modes[file] || 'table') === 'text' && textMode.gutter) textMode.gutter();
    else if (!pane.contains(document.activeElement)) show();
  }

  // ------------------------------------------------------------ the side panel: problems, then a preview
  function out() {
    if (lastPreview) return;
    const n = nprob(), ch = Object.keys(changed());
    const items = [...general.map(p => ({ f: p.file || '', l: 0, e: p.error })),
      ...Object.entries(probs).flatMap(([f, m]) => [...m].map(([l, e]) => ({ f, l, e })))];
    $('#out').innerHTML = `<div class="eo-sec"><div class="eo-h">Check</div>
      ${n ? `<div class="eo-list">${items.map(p => `<button type="button" class="eo-p" data-goto="${esc(p.f)}:${p.l}"><span class="mono">${esc(p.f.replace(/\.csv$/, ''))}${p.l ? ':' + p.l : ''}</span>${esc(p.e)}</button>`).join('')}</div>
        <p class="faint small">A policy with any problem does not load: there is no partly applied policy.</p>`
      : `<div class="eo-ok">${icon('check')}<div><b>${ch.length ? 'The edit loads' : ov.state === 'ok' ? 'The policy loads' : 'Nothing to check yet'}</b><span>${ch.length ? 'Preview to see what it changes for whom' : 'every change is checked as you make it'}</span></div></div>`}</div>
      ${ch.length ? `<div class="eo-sec"><div class="eo-h">Changed</div>${ch.map(f => {
        const a = orig(f).split('\n'), b = texts[f].split('\n');
        const sa = new Set(a), sb = new Set(b);
        const plus = b.filter(x => x && !sa.has(x)).length, minus = a.filter(x => x && !sb.has(x)).length;
        return `<button type="button" class="eo-f" data-f="${f}">${icon(ICON[f])}<span>${esc(f)}</span><span class="plus">+${plus}</span><span class="minus">−${minus}</span></button>`;
      }).join('')}</div>` : ''}
      <div class="eo-sec eo-tip"><div class="eo-h">Keys</div><div class="faint small">${file === QF && !editq ? 'read only here' : file === QF ? `<span class="kbd">Tab</span> indents: a line starting with a space goes on from the line before`
        : `<span class="kbd">Enter</span> leaves a cell · <span class="kbd">Tab</span> moves on · rows' <span class="kbd">${icon('copy')}</span> duplicates`}</div></div>`;
  }
  function testsBlock(ts) {
    if (!ts || !ts.length) return '';
    const no = ts.filter(t => !t.pass);
    return `<div class="eo-sec"><div class="eo-h">Tests <span class="badge ${no.length ? 'refused' : 'ok'}">${ts.length - no.length} / ${ts.length} pass</span></div>
      ${no.map(t => `<div class="eo-t"><span class="chip static" style="--c:${M.color ? M.color(t.user) : 'var(--accent)'}"><span class="dot"></span>${esc(t.user)}</span>
        <div class="mono small">${esc(t.query)}</div><div class="small">expected ${esc(t.expect)}${t.value ? ' ' + esc(t.value) : ''}, got <b>${esc(t.got)}</b></div></div>`).join('')}</div>`;
  }
  function prMarkdown(r) {
    const d = r.diff || [], ts = r.tests || [], no = ts.filter(t => !t.pass);
    const lines = [`### Policy change summary (\`${ov.dir || 'policy'}\`)`];
    if (!d.length) lines.push('\nNo entitlement changes (`qsp.diff` is empty).');
    else {
      lines.push('', '| User / Scope | Table | Change | Detail |', '|---|---|---|---|');
      d.forEach(x => lines.push(`| \`${x.user || 'policy'}\` | \`${x.tbl || '-'}\` | **${x.change}** | \`${x.detail}\` |`));
    }
    if (ts.length) {
      lines.push('', `**Tests:** ${ts.length - no.length} / ${ts.length} pass`);
      no.forEach(t => lines.push(`- ❌ \`tests.csv:${t.line}\` (\`${t.user}\`): \`${t.query}\` — expected \`${t.expect}${t.value ? ' ' + t.value : ''}\`, got \`${t.got}\``));
    }
    return lines.join('\n');
  }
  async function preview(apply = false) {
    const files = changed();
    if (!Object.keys(files).length && ov.state === 'ok') { toast('Nothing changed yet'); return; }
    lastPreview = 'loading';
    $('#out').innerHTML = '<div class="loading" style="height:160px"><div class="spinner"></div></div>';
    let r;
    try { r = await api('preview', { files, apply }); } catch (e) { lastPreview = null; out(); toast(e.message, true); return; }
    if (!r.ok) { lastPreview = null; setProblems(r.problems); rail(); status(); show(); return; }
    lastPreview = r;
    setProblems([]); rail(); status();
    const d = r.diff, users = [...new Set(d.filter(x => x.user).map(x => x.user))];
    const color = u => M.color ? M.color(u) : 'var(--accent)';
    const det = x => x.change === 'columns' || x.change === 'defs' ? x.detail.split(' ').map(t => `<span class="${t[0] === '+' ? 'plus' : 'minus'}">${esc(t)}</span>`).join(' ') : esc(x.detail);
    $('#out').innerHTML = `<div class="eo-sec"><div class="eo-h">${r.applied ? 'Applied to this session' : ov.state === 'ok' ? 'What would change' : 'What this policy grants'}
        <span class="spacer"></span><button class="icon-btn sm" id="close-prev" title="Back to the check">${icon('x')}</button></div>
        <div class="eo-big">${users.length ? `${users.length} user${users.length === 1 ? '' : 's'}, ${d.length} change${d.length === 1 ? '' : 's'}` : d.length ? `${d.length} policy-wide change${d.length === 1 ? '' : 's'}` : 'No one is affected'}</div>
        ${d.some(x => x.change === 'defs') ? `<p class="faint small" style="margin:6px 0 0">A lookup changes what a filter returns, not the filter: who reads which rows shows in the tests, run with the new defs.q.</p>` : ''}
        <div class="chips" style="margin-top:8px">${users.map(u => `<span class="chip static" style="--c:${color(u)}"><span class="dot"></span>${esc(u)}</span>`).join('')}</div>
        <button class="btn btn-sm" id="copy-pr" style="margin-top:10px">${icon('copy')}Copy PR summary</button></div>
      ${testsBlock(r.tests)}
      <div class="eo-sec eo-diff">${d.map(x => `<div class="eo-d"><div>${x.user ? `<span class="chip static" style="--c:${color(x.user)}"><span class="dot"></span>${esc(x.user)}</span>` : '<span class="faint">policy</span>'}
        <span class="mono">${esc(x.tbl || '')}</span><span class="chg ${esc(x.change)}">${esc(x.change)}</span></div><div class="det">${det(x)}</div></div>`).join('')}</div>`;
    $('#close-prev').onclick = () => { lastPreview = null; out(); };
    $('#copy-pr').onclick = async () => {
      try { await navigator.clipboard.writeText(prMarkdown(lastPreview)); toast('Copied the PR summary as Markdown'); }
      catch (e) { toast('Could not copy to the clipboard', true); }
    };
    if (r.applied) { await ctx.reload(); toast('Applied to this session: every view uses the edited policy. Save to keep it.'); }
  }
  async function save() {
    const files = changed(), names = Object.keys(files);
    if (!names.length) { toast('Nothing to save'); return; }
    if (!confirm(`Write ${names.join(', ')} to\n${ov.dir}?\n\nPreview first to see what it changes. The files are the policy: review them, and commit them.${names.includes(QF) ? '\n\ndefs.q is then loaded in this process, replacing what it defined.' : ''}`)) return;
    let r;
    try { r = await api('save', { files }); } catch (e) { toast(e.message, true); return; }
    ctx.S.drafts = {};
    await ctx.reload();
    toast(r.state === 'ok' ? `Saved ${names.length} file${names.length === 1 ? '' : 's'}: the policy loads` : `Saved: the policy does not load yet, ${r.problems.length} problem(s)`);
    ctx.go('edit', { file });
  }

  // ------------------------------------------------------------ wiring
  $('#preview').onclick = () => preview(false);
  $('#apply').onclick = () => preview(true);
  $('#save').onclick = save;
  $('#rail').onclick = e => { const b = e.target.closest('[data-f]'); if (b) { file = b.dataset.f; find = ''; rail(); show(); out(); } };
  $('#mode').onclick = e => {
    const b = e.target.closest('[data-m]'); if (!b) return;
    if (b.dataset.m === 'table') delete docs[file];
    modes[file] = b.dataset.m; show();
  };
  $('#revert').onclick = () => {
    texts[file] = orig(file) || HEAD(file) + '\n'; delete docs[file];
    // the members board's new, still empty groups are part of the edit being undone
    if (file === 'members.csv' && state.pendingGroups) state.pendingGroups.length = 0;
    onEdit(true); show();
  };
  $('#find').oninput = debounce(e => { find = e.target.value.trim(); if (gridHost) { gridHost.dataset.find = find; renderGrid(gridHost, gridSpec, gridCtx); } }, 120);
  const goto = g => {
    const [f, l] = g.split(':');
    if (f && FILES.includes(f)) { file = f; rail(); show(Number(l) || 0); out(); }
  };
  $('#out').onclick = e => {
    const g = e.target.closest('[data-goto]'); if (g) return goto(g.dataset.goto);
    const f = e.target.closest('[data-f]'); if (f) { file = f.dataset.f; rail(); show(); }
  };
  $('#status').onclick = e => {
    if (!e.target.closest('[data-goto-first]')) return;
    const f = Object.keys(probs).find(k => probs[k].size);
    if (f) goto(`${f}:${[...probs[f].keys()][0]}`);
  };

  rail(); head(); status();
  show(Number(ctx.S.params.line) || 0);
  if (Object.keys(changed()).length) { checking = true; status(); check(); }
  return () => closePop();
}
