// Read only the data assignment. Never execute either input report.
import fs from 'node:fs';
import {JSDOM, VirtualConsole} from 'jsdom';

export function readReport(file) {
  const text = fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '').trim();
  let json = text;
  if (text.startsWith('<')) {
    const dom = new JSDOM(text, {virtualConsole: new VirtualConsole()});
    try {
      const prefix = /^\s*window\.REPORT_DATA\s*=\s*/;
      const assignments = Array.from(dom.window.document.scripts, tag => tag.textContent)
        .filter(body => prefix.test(body));
      if (assignments.length !== 1) throw new Error('Expected one REPORT_DATA assignment');
      json = assignments[0].replace(prefix, '').replace(/;\s*$/, '');
    } finally {
      dom.window.close();
    }
  }
  const result = JSON.parse(json);
  if (!result?.schemaVersion || !Array.isArray(result.findings)) {
    throw new Error('Expected a versioned report or assessment bridge');
  }
  return result;
}

// Do not print current values, account names or evidence in the diff.
// Findings are identified within one run. Repetitions keep their occurrence order.
function indexRows(rows) {
  const groups = new Map();
  for (const [index, row] of rows.entries()) {
    const key = JSON.stringify([row?.checkId, row?.setting]);
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push({row, index});
  }
  return groups;
}

const type = v => v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v;

export function differences(reference, candidate) {
  const issues = [];
  function compareRows(left, right, path) {
    const before = indexRows(left);
    const after = indexRows(right);
    for (const key of new Set([...before.keys(), ...after.keys()])) {
      const a = before.get(key) ?? [];
      const b = after.get(key) ?? [];
      for (let i = 0; i < Math.max(a.length, b.length); i++) {
        const {index, row} = a[i] ?? b[i];
        const id = /^[A-Z0-9.-]+$/.test(row?.checkId) ? ' ' + row.checkId : '';
        const where = `${path}[${index}${id}]`;
        if (!a[i] || !b[i]) issues.push(where + (!a[i] ? ' added row' : ' missing row'));
        else walk(a[i].row, b[i].row, where);
      }
    }
  }
  function walk(a, b, path) {
    if (a === b) return;
    if (type(a) !== type(b)) {
      issues.push(`${path} expected ${type(a)}, got ${type(b)}`);
    } else if (Array.isArray(a)) {
      if (path === '$.findings' || path === '$.indicators') return compareRows(a, b, path);
      if (a.length !== b.length) issues.push(`${path} length ${a.length} → ${b.length}`);
      // PowerShell hashtable enumeration can reorder a finding's framework IDs.
      // The ordered catalog, headline selection and historical series are significant.
      if (path.endsWith('].frameworks') && [...a, ...b].every(v => typeof v === 'string')) {
        a = [...a].sort();
        b = [...b].sort();
      }
      for (let i = 0; i < Math.min(a.length, b.length); i++) walk(a[i], b[i], `${path}[${i}]`);
    } else if (type(a) === 'object') {
      for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
        const child = path + '.' + k;
        if (!Object.hasOwn(b, k)) issues.push(child + ' missing field');
        else if (!Object.hasOwn(a, k)) issues.push(child + ' added field');
        else walk(a[k], b[k], child);
      }
    } else {
      issues.push(path + ' changed value');
    }
  }
  walk(reference, candidate, '$');
  return issues;
}

if (import.meta.main) {
  if (process.argv.length !== 4) {
    console.error('Usage: node scripts/compare-reports.mjs <reference.html|json> <candidate.html|json>');
    process.exitCode = 2;
  } else {
    try {
      const [reference, candidate] = process.argv.slice(2).map(readReport);
      const diff = differences(reference, candidate);
      console.log(JSON.stringify({
        caseId: reference.schemaVersion === '1.1' && reference.domainSummary ? 'O04' : 'D01',
        referenceCount: reference.findings.length, candidateCount: candidate.findings.length,
        differenceCount: diff.length, differences: diff.slice(0, 50)
      }, null, 2));
      if (diff.length) process.exitCode = 1;
    } catch {
      // Parser errors can include untrusted report text.
      console.error('Could not read a report or bridge. Check both inputs and their data assignments.');
      process.exitCode = 2;
    }
  }
}
