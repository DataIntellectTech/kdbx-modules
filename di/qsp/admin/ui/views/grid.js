// the policy's files as documents a person edits in cells, not text: a csv file read as policy/files.q
// reads it (cells trimmed, a quoted cell may hold commas and "" for a quote, # starts a comment) and
// written back a line at a time - a line not edited is written exactly as it was, so a diff shows
// only what changed. And the grid that edits one: a row per line, a typed control per cell

import { esc, hq, icon } from '../lib.js';

// ---------------------------------------------------------------- the document

export function splitCsv(line) {
  const out = [];
  let cur = '', q = false;
  for (const ch of line) {
    if (ch === '"') q = !q;
    if (ch === ',' && !q) { out.push(cur); cur = ''; } else cur += ch;
  }
  out.push(cur);
  return out.map(c => {
    const s = c.trim();
    return s.length > 1 && s[0] === '"' && s.at(-1) === '"' ? s.slice(1, -1).replace(/""/g, '"') : s;
  });
}
export const quoteCell = s => (/[,"]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);

// text -> { header: [names], lines: [{kind: blank|comment|header|row, raw, cells}] }
export function parseDoc(text, defHeader) {
  const raw = text ? text.replace(/\n$/, '').split('\n') : [];
  let header = null;
  const lines = raw.map(l => {
    const t = l.trim();
    if (!t) return { kind: 'blank', raw: l };
    if (t[0] === '#') return { kind: 'comment', raw: l };
    if (!header) { header = splitCsv(l.replace(/^﻿/, '')).filter((c, i, a) => c || i < a.length - 1); return { kind: 'header', raw: l }; }
    return { kind: 'row', raw: l, cells: splitCsv(l) };
  });
  const doc = { header: header || defHeader.split(','), lines };
  if (!header) doc.lines.unshift({ kind: 'header', raw: defHeader });
  for (const l of doc.lines) if (l.kind === 'row') while (l.cells.length < doc.header.length) l.cells.push('');
  return doc;
}

export function serialize(doc) {
  const n = doc.header.length;
  return doc.lines.map(l => {
    if (l.kind !== 'row' || !l.dirty) return l.raw;
    let cells = l.cells.slice(0, Math.max(n, l.cells.findLastIndex(c => c !== '') + 1));
    return cells.map(quoteCell).join(',');
  }).join('\n') + '\n';
}

export const col = (doc, name) => doc.header.indexOf(name);
export const rowsOf = doc => doc.lines.map((l, i) => [l, i]).filter(([l]) => l.kind === 'row');
export function setCell(doc, i, c, v) {
  const l = doc.lines[i];
  if (!l || l.kind !== 'row') return;
  while (l.cells.length <= c) l.cells.push('');
  if (l.cells[c] === v) return false;
  l.cells[c] = v; l.dirty = true;
  return true;
}
export function addRow(doc, cells, after = null) {
  const l = { kind: 'row', raw: '', cells: doc.header.map((_, i) => cells[i] ?? ''), dirty: true };
  let at = doc.lines.length;
  if (after !== null) at = after + 1;
  else while (at > 0 && doc.lines[at - 1].kind === 'blank') at--;
  doc.lines.splice(at, 0, l);
  return at;
}
export const delLine = (doc, i) => { doc.lines.splice(i, 1); };

// ---------------------------------------------------------------- the column picker

let pop = null;
export function closePop() { if (pop) { pop.remove(); pop = null; } }
document.addEventListener('mousedown', e => { if (pop && !pop.contains(e.target) && !e.target.closest('.gcols')) closePop(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') closePop(); });

// the columns cell of a grant: '*' or space-separated names, picked from the table's columns
export function pickColumns(anchor, { table, all, types = {}, value, onChange }) {
  closePop();
  let cur = value === '*' ? '*' : value.split(/\s+/).filter(Boolean);
  const known = all.length ? all : (cur === '*' ? [] : cur);
  pop = document.createElement('div');
  pop.className = 'gpop';
  const paint = () => {
    const star = cur === '*';
    const set = new Set(star ? known : cur);
    const unknown = star ? [] : cur.filter(c => !known.includes(c));
    const f = (pop.querySelector('.gpop-find')?.value || '').toLowerCase();
    const list = [...known, ...unknown].filter(c => !f || c.toLowerCase().includes(f));
    pop.innerHTML = `<div class="gpop-head"><b>${esc(table || 'columns')}</b><span>${star ? 'every column' : `${set.size} of ${known.length}`}</span></div>
      <label class="gpop-star"><span class="gsw ${star ? 'on' : ''}"></span>Every column <span class="mono faint">*</span><span class="faint small">, and any added later</span></label>
      <input class="gpop-find" placeholder="find a column" value="${esc(f)}">
      <div class="gpop-list ${star ? 'dim' : ''}">${list.map(c => `<label class="gpop-col ${unknown.includes(c) ? 'unk' : ''}"><input type="checkbox" value="${esc(c)}" ${set.has(c) ? 'checked' : ''}>
        <span class="mono">${esc(c)}</span><span class="gty">${esc(unknown.includes(c) ? 'not in table' : types[c] || '')}</span></label>`).join('') || '<div class="faint small" style="padding:8px">no columns known for this table</div>'}</div>
      <div class="gpop-foot"><button class="btn btn-sm ghost" data-p="none">none</button><button class="btn btn-sm ghost" data-p="all">all listed</button><span class="spacer"></span><button class="btn btn-sm" data-p="done">done</button></div>`;
    const fi = pop.querySelector('.gpop-find');
    fi.oninput = () => { const at = fi.selectionStart; paint(); const n = pop.querySelector('.gpop-find'); n.focus(); n.setSelectionRange(at, at); };
  };
  const emit = () => onChange(cur === '*' ? '*' : cur.join(' '));
  pop.addEventListener('click', e => {
    if (e.target.closest('.gpop-star')) { e.preventDefault(); cur = cur === '*' ? [...known] : '*'; emit(); paint(); return; }
    const b = e.target.closest('[data-p]');
    if (!b) return;
    if (b.dataset.p === 'done') return closePop();
    cur = b.dataset.p === 'all' ? [...known] : [];
    emit(); paint();
  });
  pop.addEventListener('change', e => {
    if (e.target.type !== 'checkbox') return;
    const base = cur === '*' ? [...known] : cur;
    const c = e.target.value;
    cur = e.target.checked ? [...known, ...base.filter(x => !known.includes(x))].filter(x => x === c || base.includes(x)) : base.filter(x => x !== c);
    emit();
    pop.querySelector('.gpop-head span').textContent = `${cur.length} of ${known.length}`;
    pop.querySelector('.gpop-list').classList.remove('dim');
    pop.querySelector('.gsw').classList.remove('on');
  });
  document.body.append(pop);
  paint();
  const r = anchor.getBoundingClientRect();
  const h = pop.offsetHeight, w = pop.offsetWidth;
  pop.style.left = Math.max(8, Math.min(r.left, innerWidth - w - 12)) + 'px';
  pop.style.top = (r.bottom + h + 8 < innerHeight ? r.bottom + 6 : Math.max(8, r.top - h - 6)) + 'px';
  pop.querySelector('.gpop-find').focus();
}

// ---------------------------------------------------------------- cells

const autosize = ta => { ta.style.height = 'auto'; ta.style.height = ta.scrollHeight + 'px'; };

// the columns cell, summarised: every column, or the first few names and how many more
export function colsSummary(v, all) {
  if (v === '*') return `<span class="gall">every column</span>`;
  const cs = v.split(/\s+/).filter(Boolean);
  if (!cs.length) return `<span class="gnone">pick columns</span>`;
  // names the table does not have first: they are what stops the policy loading
  const unk = all.length ? cs.filter(c => !all.includes(c)) : [];
  const show = [...unk, ...cs.filter(c => !unk.includes(c))].slice(0, 3);
  return show.map(c => `<span class="gcc ${unk.includes(c) ? 'unk' : ''}" ${unk.includes(c) ? 'data-tip="not a column of this table"' : ''}>${esc(c)}</span>`).join('') +
    (cs.length > show.length ? `<span class="gmore">+${cs.length - show.length}</span>` : '') +
    (all.length ? `<span class="gof ${unk.length ? 'bad' : ''}">${unk.length ? `${unk.length} unknown` : `${cs.length}/${all.length}`}</span>` : '');
}

function cellHtml(c, v, row, ctx) {
  const ph = c.placeholder ? ` placeholder="${esc(c.placeholder)}"` : '';
  switch (c.type) {
    case 'select': {
      const opts = c.options(row, ctx);
      const has = opts.some(([o]) => o === v);
      return `<select class="gc gsel">${has ? '' : `<option value="${esc(v)}" selected>${esc(v || c.placeholder || '—')}${v ? ' ?' : ''}</option>`}${opts.map(([o, lab]) => `<option value="${esc(o)}" ${o === v ? 'selected' : ''}>${esc(lab ?? o)}</option>`).join('')}</select>`;
    }
    case 'combo':
      return `${c.dot ? `<span class="gdot" style="--c:${c.dot(v)}"></span>` : ''}<input class="gc ${c.mono ? 'mono' : ''}" list="dl-${c.key}" value="${esc(v)}"${ph} spellcheck="false">`;
    case 'seg':
      return `<div class="gseg">${c.options.map(o => `<button type="button" class="${o === v ? 'on' : ''}" data-seg="${esc(o)}">${esc(o)}</button>`).join('')}</div>`;
    case 'cols':
      return `<button type="button" class="gcols">${colsSummary(v, c.all(row, ctx))}</button>`;
    case 'q':
      return `<div class="gq"><pre aria-hidden="true">${hq(v)}\n</pre><textarea class="gc" rows="1" spellcheck="false"${ph}>${esc(v)}</textarea></div>`;
    case 'long':
      return `<textarea class="gc glong ${c.mono ? 'mono' : ''}" rows="1"${ph}>${esc(v)}</textarea>`;
    case 'num':
      return `<input class="gc mono num" value="${esc(v)}"${ph} inputmode="decimal" spellcheck="false">`;
    default:
      return `<input class="gc ${c.type === 'mono' ? 'mono' : ''}" value="${esc(v)}"${ph} spellcheck="false">`;
  }
}

// ---------------------------------------------------------------- the grid

// host: element; spec: { cols: [{key, label, type, width, ...}], newRow(), addLabel, hint(cells) };
// ctx: { doc, problems: Map line->msg, changed(structural), lists }
export function renderGrid(host, spec, ctx) {
  const { doc } = ctx;
  const cols = spec.cols.filter(c => col(doc, c.key) >= 0 || c.always);
  const ci = c => col(doc, c.key);
  const find = (host.dataset.find || '').toLowerCase();
  const tmpl = `44px ${cols.map(c => c.width || 'minmax(120px,1fr)').join(' ')} 58px`;
  let n = 0, prev = null;
  const lists = cols.filter(c => c.type === 'combo').map(c => `<datalist id="dl-${c.key}">${(c.list(ctx) || []).map(x => `<option value="${esc(x)}">`).join('')}</datalist>`).join('');
  const body = doc.lines.map((l, i) => {
    if (l.kind === 'comment') {
      if (find) return '';
      return `<div class="gr gcmt" data-i="${i}"><div class="gln">${i + 1}</div><div class="gcmt-t"><span class="gcmt-h">#</span><input class="gc" value="${esc(l.raw.replace(/^\s*#\s?/, ''))}" spellcheck="false"></div>
        <div class="gact"><button type="button" data-act="addhere" data-tip="add a row in this section">${icon('plus')}</button><button type="button" data-act="del" data-tip="delete this comment">${icon('x')}</button></div></div>`;
    }
    if (l.kind !== 'row') { if (l.kind === 'comment') prev = null; return ''; }
    const cells = l.cells;
    if (find && !cells.join(' ').toLowerCase().includes(find)) return '';
    n++;
    const before = prev; prev = cells;
    const p = ctx.problems.get(i + 1), h = !p && spec.hint ? spec.hint(cells, ctx) : null;
    return `<div class="gr ${p ? 'bad' : h ? 'hint-' + h.level : ''} ${l.dirty ? 'dirty' : ''}" data-i="${i}">
      <div class="gln" ${p || h ? `data-tip="${esc(p || h.msg)}"` : ''}>${i + 1}</div>
      ${cols.map(c => `<div class="gcell t-${c.type || 'text'} ${c.repeat && before && before[ci(c)] === cells[ci(c)] ? 'rep' : ''}" data-c="${ci(c)}" data-k="${c.key}">${cellHtml(c, cells[ci(c)] ?? '', cells, ctx)}</div>`).join('')}
      <div class="gact"><button type="button" data-act="dup" data-tip="duplicate">${icon('copy')}</button><button type="button" data-act="del" data-tip="delete this row">${icon('x')}</button></div>
      ${p || h ? `<div class="gmsg ${p ? 'bad' : h.level}">${esc(p || h.msg)}</div>` : ''}
    </div>`;
  }).join('');
  host.innerHTML = `${lists}<div class="grid" style="--tmpl:${tmpl}">
    <div class="gr ghead"><div class="gln">#</div>${cols.map(c => `<div class="gh" ${c.about ? `data-tip="${esc(c.about)}"` : ''}>${esc(c.label)}</div>`).join('')}<div></div></div>
    ${body || `<div class="gempty">${find ? 'no rows match' : esc(spec.empty || 'no rows yet')}</div>`}
    <button type="button" class="gadd" data-act="add">${icon('plus')}${esc(spec.addLabel || 'add a row')}</button>
  </div>`;
  host.querySelectorAll('textarea.gc').forEach(autosize);
  host.dataset.count = n;

  const rowOf = el => Number(el.closest('[data-i]')?.dataset.i);
  const write = (el, v) => {
    const i = rowOf(el), cell = el.closest('.gcell');
    if (el.closest('.gcmt')) { doc.lines[i].raw = v ? `# ${v}` : '#'; ctx.changed(false); return; }
    if (!cell) return;
    if (setCell(doc, i, Number(cell.dataset.c), v)) {
      el.closest('.gr').classList.add('dirty');
      const c = cols.find(x => x.key === cell.dataset.k);
      if (c && c.dot) cell.querySelector('.gdot')?.style.setProperty('--c', c.dot(v));
      ctx.changed(false, c);
    }
  };
  host.oninput = e => {
    const el = e.target;
    if (!el.classList.contains('gc')) return;
    if (el.tagName === 'TEXTAREA') {
      autosize(el);
      const pre = el.previousElementSibling;
      if (pre && pre.tagName === 'PRE') pre.innerHTML = hq(el.value) + '\n';
    }
    write(el, el.tagName === 'SELECT' ? el.value : el.value.replace(/\n/g, ' '));
  };
  host.onchange = e => {
    // a change that decides what other cells offer (the table a grant reads) redraws the row's grid
    const cell = e.target.closest('.gcell');
    const c = cell && cols.find(x => x.key === cell.dataset.k);
    if (c && c.redraw) renderGrid(host, spec, ctx);
  };
  host.onkeydown = e => {
    if (e.key === 'Enter' && e.target.tagName === 'TEXTAREA' && !e.shiftKey) { e.preventDefault(); e.target.blur(); }
  };
  host.onclick = e => {
    const seg = e.target.closest('[data-seg]');
    if (seg) { write(seg, seg.dataset.seg); renderGrid(host, spec, ctx); return; }
    const cb = e.target.closest('.gcols');
    if (cb) {
      const i = rowOf(cb), cell = cb.closest('.gcell'), c = cols.find(x => x.key === cell.dataset.k);
      const cells = doc.lines[i].cells;
      pickColumns(cb, {
        table: c.table(cells), all: c.all(cells, ctx), types: c.types ? c.types(cells, ctx) : {}, value: cells[Number(cell.dataset.c)] || '',
        onChange: v => { write(cb, v); cb.innerHTML = colsSummary(v, c.all(doc.lines[i].cells, ctx)); },
      });
      return;
    }
    const a = e.target.closest('[data-act]');
    if (!a) return;
    const i = rowOf(a);
    let focus = null;
    if (a.dataset.act === 'del') delLine(doc, i);
    else if (a.dataset.act === 'dup') focus = addRow(doc, [...doc.lines[i].cells], i);
    else if (a.dataset.act === 'add') focus = addRow(doc, spec.newRow ? spec.newRow(ctx) : []);
    else if (a.dataset.act === 'addhere') {
      let j = i;
      while (j + 1 < doc.lines.length && doc.lines[j + 1].kind !== 'comment') j++;
      while (j > i && doc.lines[j].kind === 'blank') j--;
      focus = addRow(doc, spec.newRow ? spec.newRow(ctx) : [], j);
    }
    ctx.changed(true);
    renderGrid(host, spec, ctx);
    if (focus !== null) {
      const r = host.querySelector(`.gr[data-i="${focus}"]`);
      r?.scrollIntoView({ block: 'nearest' });
      r?.querySelector('input.gc, textarea.gc, select.gc')?.focus();
    }
  };
}

// the problems a check found, marked on a grid already drawn - without redrawing it, so the cell
// being typed in keeps its place
export function markGrid(host, problems) {
  host.querySelectorAll('.gr[data-i]').forEach(r => {
    const i = Number(r.dataset.i), p = problems.get(i + 1);
    const ln = r.querySelector('.gln');
    r.classList.toggle('bad', !!p);
    if (p) ln.dataset.tip = p; else if (!r.className.includes('hint-')) delete ln.dataset.tip;
    let m = r.querySelector('.gmsg.bad');
    if (p && !m) { m = document.createElement('div'); m.className = 'gmsg bad'; r.append(m); }
    if (m) { if (p) m.textContent = p; else m.remove(); }
  });
}
