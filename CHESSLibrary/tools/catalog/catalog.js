"use strict";
(() => {
const data = window.CHESS_CATALOG;
const root = document.getElementById("chess-catalog");
// Superscript and subscript characters match their plain forms, so "Na+" finds "Na⁺".
const fold = s => String(s).normalize("NFKD").replace(/[̀-ͯ]/g, "").replace(/−/g, "-").toLowerCase();
const el = (tag, text, cls) => {
  const e = document.createElement(tag);
  if (text !== undefined) e.textContent = text;
  if (cls) e.className = cls;
  return e;
};

const header = el("div", undefined, "cc-header");
const search = el("input", undefined, "cc-search");
search.type = "search";
search.placeholder = "Search all kinds: name, display name, alias, catalog number, PubChem ID";
const meta = el("div", undefined, "cc-meta");
const summary = el("span");
meta.append(summary, el("span", " Libraries: " + data.libraries.join(", ") + "."));
const kinds = el("div", undefined, "cc-kinds");
header.append(search, meta, kinds);
const tables = el("div");
root.append(header, tables);
let only = null; // the single kind shown, or null for all

const views = data.tables.map(t => {
  const section = el("section");
  section.id = "cc-" + t.id;
  const heading = el("div", undefined, "cc-title");
  const filter = el("input", undefined, "cc-filter");
  filter.type = "search";
  filter.placeholder = "Filter " + t.title.toLowerCase() + " (any column)";
  const table = el("table");
  const headRow = table.createTHead().insertRow();
  const columns = [...t.columns, "Library", "Source file"];
  const body = table.createTBody();
  const rows = t.rows.map(([cells, keys, library, file], index) => {
    const tr = el("tr");
    const values = [...cells, library, file || "(built in)"];
    values.forEach((v, i) => tr.appendChild(el("td", v, i >= cells.length ? "cc-source" : "")));
    return { tr, values, index, keys: keys.map(fold), text: fold(values.join("\n")) };
  });
  const view = { table: t, section, heading, filter, body, rows, sort: null };
  columns.forEach((c, i) => {
    const th = el("th", c);
    th.onclick = () => {
      view.sort = view.sort && view.sort.column === i ? (view.sort.dir === 1 ? { column: i, dir: -1 } : null) : { column: i, dir: 1 };
      [...headRow.cells].forEach((h, j) => h.textContent = columns[j] + (view.sort && view.sort.column === j ? (view.sort.dir === 1 ? " ▲" : " ▼") : ""));
      update();
    };
    headRow.appendChild(th);
  });
  filter.oninput = () => update();
  const scroll = el("div", undefined, "cc-scroll");
  scroll.appendChild(table);
  section.append(heading, filter, scroll);
  tables.appendChild(section);
  view.button = el("button");
  view.button.onclick = () => { only = only === t.id ? null : t.id; update(); root.scrollIntoView(); };
  view.button.type = "button";
  kinds.appendChild(view.button);
  return view;
});

// Blank cells stay at the bottom in both directions.
function compare(a, b, dir) {
  if (a === "" || b === "") return (a === "") - (b === "");
  return dir * String(a).localeCompare(String(b), undefined, { numeric: true });
}

// 0: a key equals the query; 1: a key holds every term; -1: no match.
function score(row, query, terms) {
  if (!query) return 1;
  if (row.keys.includes(query)) return 0;
  return terms.every(term => row.keys.some(k => k.includes(term))) ? 1 : -1;
}

function update() {
  const query = fold(search.value.trim());
  const terms = query.split(/\s+/).filter(Boolean);
  let total = 0;
  for (const v of views) {
    const filterTerms = fold(v.filter.value).split(/\s+/).filter(Boolean);
    let shown = [];
    let matches = 0;
    for (const r of v.rows) {
      r.score = score(r, query, terms);
      if (r.score >= 0) matches++;
      if (r.score >= 0 && filterTerms.every(term => r.text.includes(term))) shown.push(r);
    }
    shown.sort((a, b) => v.sort ? compare(a.values[v.sort.column], b.values[v.sort.column], v.sort.dir) || a.index - b.index
                                 : a.score - b.score || a.index - b.index);
    for (const r of shown) r.tr.cells[0].className = query && r.score === 0 ? "cc-hit" : "";
    v.body.replaceChildren(...shown.map(r => r.tr));
    const count = shown.length === v.rows.length ? String(v.rows.length) : shown.length + " of " + v.rows.length;
    v.heading.textContent = v.table.title + " (" + count + ")";
    v.button.textContent = v.table.title + " " + (query ? matches : v.rows.length);
    v.button.className = (only === v.table.id ? "cc-on" : "") + ((query ? matches : v.rows.length) ? "" : " cc-none");
    v.section.hidden = only ? only !== v.table.id : Boolean(query) && matches === 0;
    total += shown.length;
  }
  summary.textContent = total + " rows.";
}

search.oninput = update;
update();
})();
