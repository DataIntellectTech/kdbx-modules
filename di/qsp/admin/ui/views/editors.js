// an editor for each policy file: what its cells are and what they may hold. Most files are a grid
// (grid.js); config.csv is a page of settings, members.csv a board of groups, functions.csv a grid
// beside the whitelist it changes

import { esc, icon } from '../lib.js';
import { renderGrid, rowsOf, col, setCell, addRow, delLine } from './grid.js';

const TYPES = [['b', 'boolean'], ['g', 'guid'], ['x', 'byte'], ['h', 'short'], ['i', 'int'], ['j', 'long'], ['e', 'real'], ['f', 'float'],
  ['c', 'char'], ['s', 'symbol'], ['p', 'timestamp'], ['m', 'month'], ['d', 'date'], ['z', 'datetime'], ['n', 'timespan'], ['u', 'minute'],
  ['v', 'second'], ['t', 'time']];
const TYPE_OPTS = [...TYPES.map(([c, n]) => [c, `${c}  ${n}`]), ...TYPES.map(([c, n]) => [c.toUpperCase(), `${c.toUpperCase()}  ${n} list`])];
const TEMPORAL = new Set(['p', 'm', 'd', 'z', 'n', 'u', 'v', 't', 'timestamp', 'month', 'date', 'datetime', 'timespan', 'minute', 'second', 'time']);

// ---------------------------------------------------------------- grids

const GRANTS = {
  addLabel: 'add a grant', empty: 'no grants: the policy grants nothing',
  newRow: () => ['', '', '*', ''],
  cols: [
    { key: 'entity', label: 'Who', type: 'combo', width: 'minmax(120px,.8fr)', placeholder: 'user or group', about: 'a user, or a group (members.csv)',
      list: x => x.lists.entities, dot: null, repeat: true },
    { key: 'tbl', label: 'Table', type: 'select', width: 'minmax(110px,.7fr)', redraw: true,
      options: (r, x) => x.lists.tables.map(t => [t]) },
    { key: 'columns', label: 'Columns', type: 'cols', width: 'minmax(190px,1.25fr)', about: 'the columns it may read: * is every column, and any added later',
      table: r => r[1], all: (r, x) => x.lists.colsOf(r[1]), types: (r, x) => x.lists.typesOf(r[1]) },
    { key: 'filter', label: 'Rows', type: 'q', width: 'minmax(220px,1.9fr)', placeholder: 'every row', about: 'a q where clause, added to every query: blank is every row. qsp.USER is the user asking' },
  ],
  hint: (c, x) => !c[0] ? { level: 'warn', msg: 'Who is this for? A grant naming no one does not load: name a user or a group.' }
    : c[1] && !x.lists.tables.includes(c[1]) ? { level: 'warn', msg: `${c[1]} is not in tables.csv` } : null,
};

const TABLES = {
  addLabel: 'add a table', newRow: () => [],
  cols: [
    { key: 'tbl', label: 'Table', type: 'combo', mono: true, width: 'minmax(140px,.8fr)', list: x => x.lists.dbTables, redraw: true },
    { key: 'partition', label: 'Partitioned by', type: 'select', width: 'minmax(130px,.7fr)', about: 'the column a partitioned table is split by: blank for a table in memory or splayed',
      options: (r, x) => [['', 'not partitioned'], ...x.lists.colsOf(r[0]).filter(c => TEMPORAL.has(x.lists.typesOf(r[0])[c] || '')).map(c => [c])] },
    { key: 'mingroup', label: 'Min group', type: 'num', width: '110px', placeholder: '—', about: 'the fewest rows an aggregate testing hidden columns must summarise' },
    { key: 'description', label: 'Description', type: 'long', width: 'minmax(200px,2fr)', placeholder: 'what the table holds, for query writers' },
  ],
};

const SCHEMA = {
  addLabel: 'add a column', newRow: () => [],
  cols: [
    { key: 'tbl', label: 'Table', type: 'combo', mono: true, width: 'minmax(110px,.7fr)', list: x => x.lists.tables, repeat: true },
    { key: 'col', label: 'Column', type: 'mono', width: 'minmax(120px,.8fr)' },
    { key: 'typ', label: 'Type', type: 'select', width: '128px', options: () => TYPE_OPTS },
    { key: 'att', label: 'Attr', type: 'select', width: '78px', options: () => [['', '—'], ['s', 's'], ['u', 'u'], ['p', 'p'], ['g', 'g']] },
    { key: 'bytes', label: 'Bytes/row', type: 'num', width: '96px', about: 'measured bytes per row, for estimate' },
    { key: 'description', label: 'Description', type: 'long', width: 'minmax(200px,2.2fr)', placeholder: 'what the column means' },
  ],
};

const GATEWAYS = {
  addLabel: 'add a gateway login', newRow: () => [],
  cols: [
    { key: 'login', label: 'Login', type: 'mono', width: 'minmax(160px,1fr)', about: 'a login that may run a query as a named user: trust it as much as the policy' },
    { key: 'users', label: 'May name users from', type: 'combo', width: 'minmax(160px,1fr)', placeholder: 'any user', list: x => x.lists.groups },
  ],
};

const TERMS = {
  addLabel: 'add a term', newRow: () => [],
  cols: [
    { key: 'term', label: 'Term', type: 'mono', width: 'minmax(110px,.6fr)' },
    { key: 'meaning', label: 'Meaning', type: 'long', width: 'minmax(170px,1.1fr)' },
    { key: 'formula', label: 'Formula', type: 'long', width: 'minmax(170px,1.1fr)' },
    { key: 'q', label: 'Example q', type: 'q', width: 'minmax(220px,1.5fr)' },
    { key: 'tables', label: 'Tables', type: 'long', mono: true, width: 'minmax(90px,.6fr)', placeholder: 'space separated' },
    { key: 'caveat', label: 'Caveat', type: 'long', width: 'minmax(140px,.9fr)' },
    { key: 'params', label: 'Params', type: 'mono', width: 'minmax(110px,.7fr)', placeholder: 'date:d,sym:s' },
    { key: 'example', label: 'Example args', type: 'mono', width: 'minmax(110px,.7fr)' },
  ],
};

const TESTS = {
  addLabel: 'add a test', newRow: x => [x.lists.users[0] || '', '', 'rows'],
  cols: [
    { key: 'user', label: 'As', type: 'combo', width: 'minmax(100px,.5fr)', list: x => x.lists.users, dot: null, repeat: true },
    { key: 'query', label: 'Query', type: 'q', width: 'minmax(260px,1.9fr)' },
    { key: 'expect', label: 'Expect', type: 'select', width: '104px',
      options: () => [['rows'], ['empty'], ['runs'], ['refused'], ['equals']] },
    { key: 'value', label: 'Value', type: 'long', mono: true, width: 'minmax(120px,.8fr)', placeholder: '—', about: 'refused: text the refusal contains; equals: the q value' },
    { key: 'note', label: 'Note', type: 'long', width: 'minmax(180px,1.4fr)' },
  ],
};

export const GRID_SPECS = { 'grants.csv': GRANTS, 'tables.csv': TABLES, 'schema.csv': SCHEMA, 'gateways.csv': GATEWAYS, 'terms.csv': TERMS, 'tests.csv': TESTS };

// the entity cells take the policy's colours
export function colourGrids(color) {
  GRANTS.cols[0].dot = color;
  TESTS.cols[0].dot = color;
}

// ---------------------------------------------------------------- config.csv: a page of settings

const SETTINGS = {
  requirepartition: ['Require a partition', 'Refuse a query that would scan every partition. Turn on for anything an LLM talks to.'],
  maxpartitions: ['Max partitions', 'Refuse a query that would read more partitions than this.', 'partitions'],
  maxrows: ['Max result rows', 'Checked after the query runs.', 'rows'],
  maxsize: ['Max result size', 'Bytes, checked after the query runs.', 'bytes'],
  precheck: ['Estimate first', 'Size each query before it runs, and refuse one that cannot fit.'],
  largeread: ['Large read', 'Rows one read may take before estimate warns and precheck refuses.', 'rows'],
  maxqueries: ['Queries a minute', 'Most queries one user may run in a minute.', 'a minute'],
  selectonly: ['Select only', 'The innermost table access must be a select.'],
  strictcolumns: ['Strict columns', 'Where clauses may use only visible columns; off lets a caller probe hidden values.'],
  rowindex: ['Row index', 'May the virtual column i be used. Its gaps show where hidden rows are.'],
  placement: ['Filter placement', 'Where the row filter goes in the where clause.'],
  attributerank: ['Attribute rank', 'Index attributes, best first.'],
  maxdepth: ['Max depth', 'Parse tree nesting limit.', 'levels'],
  clock: ['Clock', '"Now", for aged filters: a function returning a timestamp. fn:name for one in defs.q.'],
  audit: ['Audit', 'Record every decision.'],
  auditmax: ['Audit rows', 'Rows the audit log keeps, the newest.', 'rows'],
  receiptkeys: ['Receipt keys', 'Directory of signing keys; blank issues receipts unsigned.'],
  receiptcells: ['Receipt cells', 'A receipt keeps the values of a result with at most this many cells.', 'cells'],
  receiptmax: ['Receipts kept', '', 'receipts'],
  agentgroup: ['Agent group', 'The group agent users belong to: policy.q lints it.'],
  exportgroup: ['Export group', 'Members may save results out of the database. Blank is no one.'],
};
const SECTIONS = [
  ['Work limits', 'How much a permitted query may do. Off by default: turn them on for anything an LLM talks to.',
    ['requirepartition', 'maxpartitions', 'maxrows', 'maxsize', 'precheck', 'largeread', 'maxqueries']],
  ['Checks', 'How strict the rewrite is.', ['selectonly', 'strictcolumns', 'rowindex', 'placement', 'attributerank', 'maxdepth']],
  ['People and time', '', ['agentgroup', 'exportgroup', 'clock']],
  ['Audit and receipts', '', ['audit', 'auditmax', 'receiptkeys', 'receiptcells', 'receiptmax']],
];

const human = (v, unit) => {
  if (v === '0W') return unit === 'bytes' ? 'no cap' : 'no limit';
  const n = Number(v);
  if (!isFinite(n)) return '';
  if (unit === 'bytes') return n >= 1e9 ? `${+(n / 1e9).toFixed(1)} GB` : n >= 1e6 ? `${+(n / 1e6).toFixed(1)} MB` : n >= 1e3 ? `${+(n / 1e3).toFixed(1)} KB` : `${n} B`;
  const s = n >= 1e9 ? `${+(n / 1e9).toFixed(1)}B` : n >= 1e6 ? `${+(n / 1e6).toFixed(1)}M` : n >= 1e4 ? `${+(n / 1e3).toFixed(1)}k` : String(n);
  return unit ? `${s} ${unit}` : s;
};

export function renderConfig(host, x) {
  const { doc, meta } = x;
  const defs = Object.fromEntries((meta.config || []).map(c => [c.setting, c]));
  const rowFor = k => rowsOf(doc).find(([l]) => l.cells[0] === k);
  const valueOf = k => { const r = rowFor(k); return r ? r[0].cells[1] : (defs[k] ? defs[k].default : ''); };
  const known = new Set(SECTIONS.flatMap(s => s[2]));
  const others = Object.keys(defs).filter(k => !known.has(k));
  const unknownRows = rowsOf(doc).filter(([l]) => !defs[l.cells[0]]);
  const comments = doc.lines.filter(l => l.kind === 'comment').length;
  const set = (k, v) => {
    const r = rowFor(k);
    if (r) setCell(doc, r[1], 1, v);
    else addRow(doc, [k, v]);
    x.changed(true);
    paint();
  };
  const reset = k => { const r = rowFor(k); if (r) { delLine(doc, r[1]); x.changed(true); paint(); } };
  // the limit a setting had before ∞ made it unlimited, so ∞ again puts it back
  const lastLimit = {};
  const unlimited = v => v === '0W' || v === '0w';
  // ∞ flips the setting as the file has it now - typing changes the file before the page redraws,
  // so the button as drawn may be out of date
  const toggleLimit = k => {
    const v = valueOf(k), d = defs[k];
    if (!unlimited(v)) { if (v !== '') lastLimit[k] = v; return set(k, '0W'); }
    set(k, lastLimit[k] ?? (unlimited(d.default) ? '1000' : d.default));
  };

  const control = (k, v, d) => {
    const t = d ? d.qtype : 10;
    if (t === -1) return `<button type="button" class="gsw ${v === '1b' ? 'on' : ''}" data-tog="${k}" aria-pressed="${v === '1b'}"></button>`;
    if (k === 'placement') return `<div class="gseg">${['auto', 'first', 'last'].map(o => `<button type="button" class="${v === '`' + o ? 'on' : ''}" data-set="${k}" data-v="\`${o}">${o}</button>`).join('')}</div>`;
    if (t === -7 || t === -6 || t === -9) {
      const inf = v === '0W' || v === '0w';
      return `<div class="cfg-num"><input class="gc mono num" data-in="${k}" value="${inf ? '' : esc(v)}" placeholder="${inf ? 'no limit' : ''}" inputmode="numeric">
        <button type="button" class="cfg-inf ${inf ? 'on' : ''}" data-inf="${k}" data-tip="${inf ? 'set a limit' : 'no limit (0W)'}">∞</button></div>`;
    }
    if (k === 'agentgroup' || k === 'exportgroup')
      return `<input class="gc" list="dl-groups" data-in="${k}" data-sym="1" value="${esc(v.replace(/^`/, ''))}" placeholder="no one" spellcheck="false">`;
    if (t === -11) return `<input class="gc mono" data-in="${k}" data-sym="1" value="${esc(v.replace(/^`/, ''))}" placeholder="none" spellcheck="false">`;
    return `<input class="gc mono" data-in="${k}" value="${esc(v)}" spellcheck="false">`;
  };
  const item = k => {
    const d = defs[k], v = valueOf(k), r = rowFor(k);
    const [label, about, unit] = SETTINGS[k] || [k, ''];
    const changed = d && v !== d.default;
    const p = r && x.problems.get(r[1] + 1);
    const warn = k === 'requirepartition' && v !== '1b' ? 'off: a query may scan every partition' : '';
    const sub = d && (d.qtype === -7 || d.qtype === -6 || d.qtype === -9) ? human(v, unit) : '';
    return `<div class="cfg-item ${changed ? 'changed' : ''} ${p ? 'bad' : ''}" data-k="${k}">
      <div class="cfg-l"><div class="cfg-name">${esc(label)}<span class="mono">${esc(k)}</span></div>
        ${about || warn || p ? `<div class="cfg-about">${p ? `<span class="bad">${esc(p)}</span>` : warn ? `<span class="warn">${esc(warn)}</span>` : esc(about)}</div>` : ''}</div>
      <div class="cfg-r">${control(k, v, d)}<div class="cfg-sub"><span class="cfg-h">${esc(sub)}</span>${changed ? `<button type="button" class="cfg-reset" data-reset="${k}" data-tip="back to the default, ${esc(d.default)}">default ${esc(d.default.length > 12 ? '' : d.default)}↺</button>` : ''}</div></div>
    </div>`;
  };
  function paint() {
    const nchanged = Object.keys(defs).filter(k => valueOf(k) !== defs[k].default).length;
    host.innerHTML = `<datalist id="dl-groups">${x.lists.groups.map(g => `<option value="${esc(g)}">`).join('')}</datalist>
      <div class="cfg-top"><span><b>${nchanged}</b> of ${Object.keys(defs).length} settings differ from qsp's defaults</span>
        ${comments ? `<span class="faint">· ${comments} comment line${comments === 1 ? '' : 's'} kept, in Text</span>` : ''}</div>
      <div class="cfg-grid">${SECTIONS.map(([t, about, ks]) => `<section class="cfg-sec"><header><h3>${esc(t)}</h3>${about ? `<p>${esc(about)}</p>` : ''}</header>
        ${ks.filter(k => defs[k]).map(item).join('')}</section>`).join('')}
        ${others.length || unknownRows.length ? `<section class="cfg-sec"><header><h3>Other</h3></header>${others.map(item).join('')}
          ${unknownRows.map(([l, i]) => `<div class="cfg-item bad"><div class="cfg-l"><div class="cfg-name"><span class="mono">${esc(l.cells[0])}</span></div>
            <div class="cfg-about"><span class="bad">${esc(x.problems.get(i + 1) || 'not a setting qsp knows')}</span></div></div>
            <div class="cfg-r"><button type="button" class="btn btn-sm ghost" data-delrow="${i}">${icon('x')}remove</button></div></div>`).join('')}</section>` : ''}
      </div>`;
  }
  host.onclick = e => {
    const t = e.target.closest('[data-tog]'); if (t) return set(t.dataset.tog, t.classList.contains('on') ? '0b' : '1b');
    const n = e.target.closest('[data-inf]'); if (n) return toggleLimit(n.dataset.inf);
    const s = e.target.closest('[data-set]'); if (s) return set(s.dataset.set, s.dataset.v);
    const r = e.target.closest('[data-reset]'); if (r) return reset(r.dataset.reset);
    const d = e.target.closest('[data-delrow]'); if (d) { delLine(doc, Number(d.dataset.delrow)); x.changed(true); paint(); }
  };
  // typing changes the file as it goes; the page redraws once the field is left, so focus stays put
  host.oninput = e => {
    const el = e.target.closest('[data-in]'); if (!el) return;
    const k = el.dataset.in, raw = el.value.trim();
    const v = el.dataset.sym ? (raw ? raw.split(/[\s`]+/).filter(Boolean).map(s => '`' + s).join('') : '`') : raw === '' && el.classList.contains('num') ? '0W' : raw;
    const r = rowFor(k);
    if (r) setCell(doc, r[1], 1, v); else addRow(doc, [k, v]);
    x.changed(false);
    const it = el.closest('.cfg-item'), d = defs[k];
    it.classList.toggle('changed', d && v !== d.default);
    const h = it.querySelector('.cfg-h');
    if (h && d && (d.qtype === -7 || d.qtype === -6 || d.qtype === -9)) h.textContent = human(v, (SETTINGS[k] || [])[2]);
    it.querySelector('.cfg-inf')?.classList.toggle('on', unlimited(v));
  };
  host.onchange = e => { if (e.target.closest('[data-in]')) paint(); };
  // a button pressed while a field has focus keeps it there: leaving the field redraws the page,
  // which would replace the button between the press and the click, and the click would be lost
  host.onmousedown = e => { if (e.target.closest('button')) e.preventDefault(); };
  paint();
}

// ---------------------------------------------------------------- members.csv: a board of groups

export function renderMembers(host, x) {
  const { doc } = x;
  const pending = x.state.pendingGroups ||= [];
  let hl = null;
  function paint() {
    const rs = rowsOf(doc);
    // a new group waits here only until it has a member: then the file has it. Changed in place,
    // as it is kept for the session (x.state) and this view holds it
    for (let k = pending.length - 1; k >= 0; k--) if (rs.some(([l]) => l.cells[1] === pending[k])) pending.splice(k, 1);
    const groups = [...new Set([...rs.map(([l]) => l.cells[1]).filter(Boolean), ...pending])];
    const isGroup = n => groups.includes(n) || x.lists.groups.includes(n);
    const people = [...new Set(rs.map(([l]) => l.cells[0]).filter(n => n && !isGroup(n)))].sort();
    const of = u => rs.filter(([l]) => l.cells[0] === u).map(([l]) => l.cells[1]);
    const comments = doc.lines.filter(l => l.kind === 'comment').length;
    const chip = ([l, i]) => {
      const n = l.cells[0], p = x.problems.get(i + 1), g = isGroup(n);
      return `<span class="mchip ${g ? 'grp' : ''} ${p ? 'bad' : ''} ${hl && (hl === n) ? 'hl' : ''}" data-n="${esc(n)}" style="--c:${x.color(n)}" ${p ? `data-tip="${esc(p)}"` : ''}>
        ${icon(g ? 'group' : 'user')}<span>${esc(n || '(blank)')}</span><button type="button" data-del="${i}" title="take ${esc(n)} out">${icon('x')}</button></span>`;
    };
    host.innerHTML = `<datalist id="dl-ents">${x.lists.entities.map(e => `<option value="${esc(e)}">`).join('')}</datalist>
      <div class="mb">
        <div class="mb-groups">
          ${groups.map(g => {
            const ms = rs.filter(([l]) => l.cells[1] === g);
            const parents = rs.filter(([l]) => l.cells[0] === g).map(([l]) => l.cells[1]);
            const grants = x.lists.grantsOf(g);
            return `<div class="mcard ${hl && ms.some(([l]) => l.cells[0] === hl) ? 'hl' : ''}" style="--c:${x.color(g)}">
              <div class="mcard-h"><span class="mdot"></span><b>${esc(g)}</b><span class="faint">${ms.length}</span>
                ${parents.length ? `<span class="min" data-tip="${esc(g)} is in ${esc(parents.join(', '))}">in ${parents.map(esc).join(', ')}</span>` : ''}</div>
              ${grants.length ? `<div class="mgrants" data-tip="the tables ${esc(g)} is granted, in grants.csv">${icon('table')}${grants.map(t => `<span>${esc(t)}</span>`).join('')}</div>` : ''}
              <div class="mchips">${ms.map(chip).join('')}
                <input class="madd" list="dl-ents" data-g="${esc(g)}" placeholder="+ add" spellcheck="false"></div>
            </div>`;
          }).join('')}
          <div class="mcard mnew"><input class="madd" data-newgroup="1" placeholder="+ new group" spellcheck="false"></div>
        </div>
        <aside class="mb-people"><div class="mb-ph">People <span class="faint">${people.length}</span></div>
          ${people.map(u => `<div class="mperson ${hl === u ? 'hl' : ''}" data-person="${esc(u)}"><span class="mdot" style="--c:${x.color(u)}"></span><span class="mono">${esc(u)}</span>
            <span class="mof">${of(u).map(esc).join(' · ')}</span></div>`).join('') || '<div class="faint small">no one yet</div>'}
          ${comments ? `<div class="faint small" style="margin-top:12px">${comments} comment line${comments === 1 ? '' : 's'} kept, in Text</div>` : ''}
        </aside>
      </div>`;
  }
  host.onclick = e => {
    const d = e.target.closest('[data-del]');
    if (d) { delLine(doc, Number(d.dataset.del)); x.changed(true); paint(); }
  };
  host.onmouseover = e => {
    const p = e.target.closest('[data-person], .mchip');
    const n = p ? (p.dataset.person || p.dataset.n) : null;
    if (n !== hl) { hl = n; host.querySelectorAll('.mchip,.mperson').forEach(el => el.classList.toggle('hl', !!n && (el.dataset.n === n || el.dataset.person === n))); host.querySelectorAll('.mcard').forEach(c => c.classList.toggle('hl', !!n && !!c.querySelector(`.mchip[data-n="${CSS.escape(n)}"]`))); }
  };
  host.onkeydown = e => {
    if (e.key !== 'Enter') return;
    const inp = e.target.closest('.madd'); if (!inp) return;
    const v = inp.value.trim(); if (!v) return;
    if (inp.dataset.newgroup) { if (!pending.includes(v)) pending.push(v); paint(); host.querySelector(`.madd[data-g="${CSS.escape(v)}"]`)?.focus(); return; }
    const g = inp.dataset.g;
    if (rowsOf(doc).some(([l]) => l.cells[0] === v && l.cells[1] === g)) { inp.value = ''; return; }
    addRow(doc, [v, g]);
    x.changed(true); paint();
    host.querySelector(`.madd[data-g="${CSS.escape(g)}"]`)?.focus();
  };
  paint();
}

// ---------------------------------------------------------------- functions.csv: rules beside the whitelist

export function renderFunctions(host, x) {
  const { doc, meta } = x;
  const defaults = meta.fndefaults || [], never = new Set(meta.never || []);
  const spec = {
    addLabel: 'add a rule', newRow: () => ['allow', ''], empty: "No rules: the policy uses qsp's default whitelist, on the right",
    cols: [
      { key: 'action', label: 'Action', type: 'seg', width: '262px', options: ['allow', 'deny', 'call', 'joincall'] },
      { key: 'name', label: 'Function', type: 'combo', mono: true, width: 'minmax(160px,1fr)', placeholder: 'name', list: () => [...defaults, ...x.lists.defs] },
    ],
    hint: c => never.has(c[1]) && c[0] !== 'deny' ? { level: 'bad', msg: `${c[1]} is on the never list: no policy can allow it` }
      : c[0] === 'deny' && c[1] && !defaults.includes(c[1]) ? { level: 'warn', msg: `${c[1]} is not on the default whitelist: denying it changes nothing` }
      : c[0] === 'allow' && defaults.includes(c[1]) ? { level: 'warn', msg: `${c[1]} is already allowed` }
      : (c[0] === 'call' || c[0] === 'joincall') && c[1] ? { level: 'info', msg: 'Trust: qsp checks the call, not what the function does' } : null,
  };
  host.innerHTML = `<div class="fx"><div class="fx-rules"></div><aside class="fx-ref"></aside></div>`;
  const rulesEl = host.querySelector('.fx-rules'), ref = host.querySelector('.fx-ref');
  let find = '';
  const paintRef = () => {
    const rs = rowsOf(doc).map(([l]) => l.cells);
    const denied = new Set(rs.filter(c => c[0] === 'deny').map(c => c[1]));
    const added = rs.filter(c => c[0] !== 'deny' && c[1]);
    const words = defaults.filter(n => /^[a-z]/i.test(n)), ops = defaults.filter(n => !/^[a-z]/i.test(n));
    const show = n => !find || n.toLowerCase().includes(find);
    ref.innerHTML = `<div class="fx-h"><b>The whitelist</b><span class="faint">${defaults.length - [...denied].filter(n => defaults.includes(n)).length + added.filter(c => c[0] === 'allow' && !never.has(c[1]) && !defaults.includes(c[1])).length} allowed</span></div>
      <input class="gc fx-find" placeholder="find a function" value="${esc(find)}" spellcheck="false">
      <p class="faint small">Click a function to deny it, or to allow it again.</p>
      ${added.length ? `<div class="fx-sub">Added by this policy</div><div class="fx-cloud">${added.map(c => `<span class="fxn add ${never.has(c[1]) ? 'nope' : ''}" data-tip="${esc(never.has(c[1]) ? 'on the never list: this rule stops the policy loading' : c[0])}">${esc(c[1])}<em>${esc(c[0])}</em></span>`).join('')}</div>` : ''}
      <div class="fx-sub">Operators</div><div class="fx-cloud">${ops.filter(show).map(n => `<button type="button" class="fxn ${denied.has(n) ? 'off' : ''}" data-fn="${esc(n)}">${esc(n)}</button>`).join('')}</div>
      <div class="fx-sub">Functions</div><div class="fx-cloud">${words.filter(show).map(n => `<button type="button" class="fxn ${denied.has(n) ? 'off' : ''}" data-fn="${esc(n)}">${esc(n)}</button>`).join('')}</div>
      <div class="fx-sub bad">Never, whatever the policy says</div><div class="fx-cloud">${[...never].filter(show).map(n => `<span class="fxn never">${esc(n)}</span>`).join('')}</div>`;
    const fi = ref.querySelector('.fx-find');
    fi.oninput = () => { find = fi.value.toLowerCase(); const at = fi.selectionStart; paintRef(); const n = ref.querySelector('.fx-find'); n.focus(); n.setSelectionRange(at, at); };
  };
  const ctx = { ...x, changed: (structural) => { x.changed(structural); paintRef(); } };
  ref.onclick = e => {
    const b = e.target.closest('[data-fn]'); if (!b) return;
    const n = b.dataset.fn;
    const hit = rowsOf(doc).find(([l]) => l.cells[0] === 'deny' && l.cells[1] === n);
    if (hit) delLine(doc, hit[1]); else addRow(doc, ['deny', n]);
    x.changed(true);
    renderGrid(rulesEl, spec, ctx); paintRef();
  };
  renderGrid(rulesEl, spec, ctx);
  paintRef();
  return { grid: rulesEl, spec, ctx };
}

export { renderGrid };
