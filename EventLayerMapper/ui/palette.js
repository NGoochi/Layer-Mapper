/* =================================================================
   Event Layer Mapper — palette.js
   UI logic, state management, and WebView2 bridge communication
   ================================================================= */

// ─── State ───────────────────────────────────────────────────────

const state = {
  linkedBlocks: [],
  linkedSelection: new Set(),
  blocks: [],          // [{name, count}]
  engineRun: false,
  assignments: [],     // [{name, count, layer}]
  unmatched: [],       // [{name, count}]
  overrides: {},       // {blockName: layerName}
  lastApplied: {},     // {blockName: layerName} snapshot after last successful apply
  importedLayers: null, // layer defs from CSV import, or null for schema default
  blockSelection: new Set(),
  rules: [],           // [{pattern, layer}]
  ruleMode: 'specificity',
  grouped: true,
  layerNames: [],
  logExpanded: false,
};

// ─── Bridge ──────────────────────────────────────────────────────

let pendingResolve = null;

function sendToLisp(action, params) {
  return new Promise((resolve) => {
    pendingResolve = resolve;
    const msg = { action, params: params || {} };
    if (window.chrome && window.chrome.webview) {
      window.chrome.webview.postMessage(msg);
    } else {
      log('No WebView2 bridge — running in standalone mode', 'warning');
      resolve({ error: 'No bridge' });
    }
  });
}

if (window.chrome && window.chrome.webview) {
  window.chrome.webview.addEventListener('message', (event) => {
    let data = event.data;
    if (typeof data === 'string') {
      try { data = JSON.parse(data); } catch (e) { data = { raw: data }; }
    }
    // Progress updates from the bridge — show feedback without resolving the promise
    if (data && data._progress) {
      onBridgeProgress(data._progress);
      return;
    }
    if (pendingResolve) {
      const resolve = pendingResolve;
      pendingResolve = null;
      resolve(data);
    }
  });
}

let _lastProgressPct = -1;

function onBridgeProgress(text) {
  const parts = text.split('\t');
  if (parts.length === 2) {
    const current = parseInt(parts[0], 10);
    const total = parseInt(parts[1], 10);
    if (!isNaN(current) && !isNaN(total) && total > 0) {
      const pct = Math.round((current / total) * 100);
      const btn = document.getElementById('btn-apply');
      if (btn) btn.textContent = `Applying... ${pct}%`;
      // Log at every 10% increment to avoid spamming
      const bucket = Math.floor(pct / 10) * 10;
      if (bucket > _lastProgressPct) {
        _lastProgressPct = bucket;
        log(`Progress: ${current.toLocaleString()} / ${total.toLocaleString()} entities (${pct}%)`, 'info');
      }
    }
  }
}

// ─── Logging ─────────────────────────────────────────────────────

function log(msg, level = 'info') {
  const el = document.getElementById('status-log');
  const now = new Date();
  const ts = now.toLocaleTimeString('en-NZ', { hour12: false });
  const entry = document.createElement('div');
  entry.className = `log-entry ${level}`;
  entry.innerHTML = `<span class="log-time">${ts}</span>${escapeHtml(msg)}`;
  el.appendChild(entry);
  el.scrollTop = el.scrollHeight;
}

function toggleLog() {
  state.logExpanded = !state.logExpanded;
  document.getElementById('status-log').classList.toggle('expanded', state.logExpanded);
  document.getElementById('log-toggle-icon').textContent = state.logExpanded ? '\u25B2' : '\u25BC';
}

// ─── Section toggle ──────────────────────────────────────────────

function toggleSection(id) {
  const body = document.getElementById(id + '-body');
  const chev = document.getElementById(id + '-chevron');
  body.classList.toggle('collapsed');
  chev.classList.toggle('collapsed');
}

// ─── Tab switching ───────────────────────────────────────────────

function switchTab(tabId) {
  document.querySelectorAll('.tab-btn').forEach(b => {
    b.classList.toggle('active', b.dataset.tab === tabId);
  });
  document.querySelectorAll('.tab-pane').forEach(p => {
    p.classList.toggle('active', p.id === 'tab-' + tabId);
  });
}

// ─── Default Explode Patterns ────────────────────────────────────

const FALLBACK_EXPLODE_PATTERNS = [
  '*20250295 - ENCLOSURE - 20260210*',
  '*FirstNZICC_BEC_MECH_ZZ_R21*',
  '*FirstNZICC_MCK_ELEC_ZZ_ALL SYSTEMS_R21*',
  '*20250295 - FAR_STRU_BMU - 20260210*',
  '*20250295 - BCE_GUT - 20260210*',
  '*20250295 - BEC_STRU_X1_SUPERSTRUC - 20260210*',
  '*20250295 - BEC_STRU_X2_SUPERSTRUC - 20260210*',
  '*FirstNZICC_BEC_ELEC_ZZ_R21*',
  '*firstNZICC_ITL_DATA_ZZ_R21*',
  '*checkNZICC_LWK_LIHT_ZZ_SPECIALIST LIGHTING_R21*',
];

function loadDefaultExplodePatterns() {
  fetchConfig('default_explode_patterns.json').then(data => {
    if (data && data.patterns && data.patterns.length > 0) {
      state.linkedBlocks = [...data.patterns];
    } else {
      state.linkedBlocks = [...FALLBACK_EXPLODE_PATTERNS];
    }
    renderLinkedBlocks();
    log(`Loaded ${state.linkedBlocks.length} default explode patterns`, 'info');
  });
}

// ─── Layer Manager ───────────────────────────────────────────────

function toggleLayerManager() {
  const body = document.getElementById('layer-manager-body');
  const checked = document.getElementById('layer-manager-toggle').checked;
  body.classList.toggle('collapsed', !checked);
}

async function importLayerCsv() {
  log('Importing layer CSV...', 'info');
  const result = await sendToLisp('elm-import-layer-csv');
  if (result.error) {
    log(`Import error: ${result.error}`, 'error');
    return;
  }
  if (result.status === 'cancelled') {
    log('Import cancelled', 'info');
    return;
  }
  if (result.layers && result.layers.length > 0) {
    state.importedLayers = result.layers;
    state.layerNames = result.layers.map(l => l.name || l);
    populateLayerDropdowns();
    renderRules();
    log(`Imported ${result.count} layers from CSV`, 'success');
  }
}

async function exportLayerCsv() {
  log('Exporting layer CSV...', 'info');
  const result = await sendToLisp('elm-export-layer-csv');
  if (result.status === 'ok') {
    log(`Layer CSV exported to: ${result.path}`, 'success');
  } else {
    log(result.error || 'Export cancelled', 'warning');
  }
}

async function loadLayersToDrawing() {
  log('Loading layers to drawing...', 'info');
  const params = state.importedLayers ? { layers: state.importedLayers } : {};
  const result = await sendToLisp('elm-ensure-layers', params);
  if (result.error) {
    log(`Error: ${result.error}`, 'error');
    return;
  }
  const failed = result.failed || 0;
  const failedLayers = result.failedLayers || [];
  const summary = `Layers loaded: ${result.created} created, ${result.updated} updated`;
  if (failed > 0) {
    log(`${summary}, ${failed} FAILED`, 'error');
    const preview = failedLayers.slice(0, 5).join(', ');
    const more = failedLayers.length > 5 ? ` (+${failedLayers.length - 5} more)` : '';
    log(`Failed layers: ${preview}${more}`, 'error');
  } else {
    log(summary, 'success');
  }
}

// ─── Pre-Process ─────────────────────────────────────────────────

function addManualPattern() {
  const input = document.getElementById('manual-pattern-input');
  const pattern = input.value.trim();
  if (!pattern) return;
  if (state.linkedBlocks.includes(pattern)) {
    log(`Pattern already in list: ${pattern}`, 'warning');
    return;
  }
  state.linkedBlocks.push(pattern);
  input.value = '';
  renderLinkedBlocks();
  log(`Added pattern: ${pattern}`, 'success');
}

async function pickBlock() {
  log('Pick a block in the drawing...', 'info');
  const result = await sendToLisp('elm-pick-block');
  if (result.error) {
    log(result.error, 'warning');
    return;
  }
  if (result.blockName && !state.linkedBlocks.includes(result.blockName)) {
    state.linkedBlocks.push(result.blockName);
    renderLinkedBlocks();
    log(`Added: ${result.blockName}`, 'success');
  }
}

function removeSelectedLinked() {
  state.linkedBlocks = state.linkedBlocks.filter((_, i) => !state.linkedSelection.has(i));
  state.linkedSelection.clear();
  renderLinkedBlocks();
}

function renderLinkedBlocks() {
  const el = document.getElementById('linked-block-list');
  const empty = document.getElementById('linked-empty');
  if (state.linkedBlocks.length === 0) {
    el.innerHTML = '<div class="empty-msg" id="linked-empty">No linked blocks added</div>';
    return;
  }
  el.innerHTML = state.linkedBlocks.map((name, i) => {
    const sel = state.linkedSelection.has(i) ? ' selected' : '';
    return `<div class="linked-block-item${sel}" onclick="selectLinked(event, ${i})">${escapeHtml(name)}</div>`;
  }).join('');
}

function selectLinked(event, idx) {
  if (event.ctrlKey) {
    if (state.linkedSelection.has(idx)) state.linkedSelection.delete(idx);
    else state.linkedSelection.add(idx);
  } else if (event.shiftKey && state.linkedSelection.size > 0) {
    const last = Math.max(...state.linkedSelection);
    const lo = Math.min(last, idx), hi = Math.max(last, idx);
    for (let i = lo; i <= hi; i++) state.linkedSelection.add(i);
  } else {
    state.linkedSelection.clear();
    state.linkedSelection.add(idx);
  }
  renderLinkedBlocks();
}

async function runPreProcess() {
  const btn = document.getElementById('btn-preprocess');
  btn.disabled = true;
  btn.textContent = 'Running...';
  if (state.linkedBlocks.length === 0) {
    log('Starting pre-process (no linked blocks — explode will be skipped)...', 'info');
  } else {
    log('Starting pre-process...', 'info');
  }

  const result = await sendToLisp('elm-run-preprocess', { blocks: state.linkedBlocks });

  btn.disabled = false;
  btn.innerHTML = '&#9654; RUN ALL';

  if (result.error) {
    log(`Pre-process error: ${result.error}`, 'error');
    return;
  }

  if (result.steps) {
    result.steps.forEach(step => {
      if (step.step === 'explode') {
        if (step.skipped) {
          log('Explode: skipped (no linked blocks)', 'info');
        } else {
          log(`Explode: ${step.exploded || 0} of ${step.matched || 0} matched blocks exploded`, 'success');
        }
      } else if (step.step === 'normalise') {
        log(`Zero: ${step.modelSpaceChanged || 0} model entities, ${step.blockEntsChanged || 0} block entities reset`, 'success');
      } else if (step.step === 'purge') {
        log('Purge complete', 'success');
      }
    });
  }
  log('Pre-process finished', 'success');
}

async function runExplode() {
  if (state.linkedBlocks.length === 0) {
    log('Explode needs at least one linked block pattern', 'warning');
    return;
  }
  const btn = document.getElementById('btn-explode');
  const orig = btn.textContent;
  btn.disabled = true;
  btn.textContent = '...';
  log('Exploding linked blocks...', 'info');

  const result = await sendToLisp('elm-explode', { blocks: state.linkedBlocks });

  btn.disabled = false;
  btn.textContent = orig;

  if (result.error) {
    log(`Explode error: ${result.error}`, 'error');
    return;
  }
  const matched = result.matched || 0;
  const exploded = result.exploded || 0;
  const failed = result.failed || 0;
  if (failed > 0) {
    log(`Explode: ${exploded} of ${matched} matched, ${failed} failed`, 'warning');
  } else {
    log(`Explode: ${exploded} of ${matched} matched blocks exploded`, 'success');
  }
}

async function runZero() {
  const btn = document.getElementById('btn-zero');
  const orig = btn.textContent;
  btn.disabled = true;
  btn.textContent = '...';
  log('Zeroing entities (Layer 0, ByLayer)...', 'info');

  const result = await sendToLisp('elm-zero');

  btn.disabled = false;
  btn.textContent = orig;

  if (result.error) {
    log(`Zero error: ${result.error}`, 'error');
    return;
  }
  log(`Zero: ${result.modelSpaceChanged || 0} model entities, ${result.blockEntsChanged || 0} block entities reset`, 'success');
}

async function runPurge() {
  const btn = document.getElementById('btn-purge');
  const orig = btn.textContent;
  btn.disabled = true;
  btn.textContent = '...';
  log('Purging unused blocks...', 'info');

  const result = await sendToLisp('elm-purge');

  btn.disabled = false;
  btn.textContent = orig;

  if (result.error) {
    log(`Purge error: ${result.error}`, 'error');
    return;
  }
  log('Purge complete', 'success');
}

// ─── Blocks Tab ──────────────────────────────────────────────────

function toggleGrouped() {
  state.grouped = !state.grouped;
  document.getElementById('btn-grouped').classList.toggle('active', state.grouped);
  document.getElementById('btn-grouped').textContent = state.grouped ? 'Grouped' : 'Flat';
  renderBlockList();
}

function filterBlocks() {
  renderBlockList();
}

function selectAllBlocks() {
  const allNames = getAllVisibleBlockNames();
  if (state.blockSelection.size === allNames.length) {
    state.blockSelection.clear();
  } else {
    state.blockSelection = new Set(allNames);
  }
  renderBlockList();
}

function getAllVisibleBlockNames() {
  const source = state.engineRun
    ? [...state.assignments.map(a => a.name || a), ...state.unmatched.map(u => u.name || u)]
    : state.blocks.map(b => b.name);
  return source;
}

function selectBlock(event, name) {
  if (event.ctrlKey) {
    if (state.blockSelection.has(name)) state.blockSelection.delete(name);
    else state.blockSelection.add(name);
  } else if (event.shiftKey) {
    state.blockSelection.add(name);
  } else {
    state.blockSelection.clear();
    state.blockSelection.add(name);
  }
  renderBlockList();
}

function groupBlocks(blocks) {
  const groups = {};
  blocks.forEach(b => {
    const stem = extractStem(b.name);
    if (!groups[stem]) groups[stem] = [];
    groups[stem].push(b);
  });
  return groups;
}

function extractStem(name) {
  let stem = name
    .replace(/[\s_-]+\d+$/g, '')
    .replace(/_\d{3,}$/g, '')
    .replace(/\s+Copy\s+\d+$/gi, '')
    .replace(/[\s_-]+\d+[\s_-]*$/g, '');
  if (stem.length === 0) stem = name;
  return stem;
}

function getBlockLayer(name) {
  if (state.overrides[name]) return { layer: state.overrides[name], isOverride: true };
  if (state.engineRun) {
    const a = state.assignments.find(x => (x.name || x) === name);
    if (a && a.layer) return { layer: a.layer, isOverride: false };
  }
  return null;
}

function getBlockCount(name) {
  const b = state.blocks.find(x => x.name === name);
  return b ? b.count : 0;
}

function renderBlockList() {
  const container = document.getElementById('block-list-container');
  const search = document.getElementById('block-search').value.toLowerCase();
  const filter = document.getElementById('filter-dropdown').value;

  let blocks = state.blocks;
  if (search) {
    blocks = blocks.filter(b => b.name.toLowerCase().includes(search));
  }

  if (state.engineRun && filter !== 'all') {
    const unmatchedNames = new Set(state.unmatched.map(u => u.name || u));
    const overriddenNames = new Set(Object.keys(state.overrides));
    if (filter === 'unmatched') {
      blocks = blocks.filter(b => unmatchedNames.has(b.name));
    } else if (filter === 'matched') {
      blocks = blocks.filter(b => !unmatchedNames.has(b.name));
    } else if (filter === 'overridden') {
      blocks = blocks.filter(b => overriddenNames.has(b.name));
    }
  }

  if (blocks.length === 0) {
    container.innerHTML = '<div style="padding:20px;text-align:center;color:var(--text-muted)">No blocks to display</div>';
    return;
  }

  if (state.grouped) {
    renderGroupedBlocks(container, blocks);
  } else {
    renderFlatBlocks(container, blocks);
  }
}

function renderGroupedBlocks(container, blocks) {
  const groups = groupBlocks(blocks);
  const sortedKeys = Object.keys(groups).sort();
  let html = '';

  // Unmatched group first (post-engine only)
  if (state.engineRun) {
    const unmatchedNames = new Set(state.unmatched.map(u => u.name || u));
    const unmatchedBlocks = blocks.filter(b => unmatchedNames.has(b.name));
    if (unmatchedBlocks.length > 0) {
      const totalCount = unmatchedBlocks.reduce((s, b) => s + b.count, 0);
      html += `<div class="unmatched-group">`;
      html += `<div class="block-group-header" onclick="toggleGroup(this)">`;
      html += `<span class="group-chevron">&#9660;</span>`;
      html += `<span class="group-name">UNMATCHED &#9888;</span>`;
      html += `<span class="group-count">${unmatchedBlocks.length} types / ${totalCount} inst</span>`;
      html += `</div><div class="block-group-body">`;
      unmatchedBlocks.forEach(b => { html += renderBlockItem(b); });
      html += `</div></div>`;
    }
  }

  sortedKeys.forEach(stem => {
    const grp = groups[stem];
    const totalCount = grp.reduce((s, b) => s + b.count, 0);
    const layerInfo = state.engineRun ? getBlockLayer(grp[0].name) : null;
    const layerHtml = layerInfo ? `<span class="group-layer ${layerInfo.isOverride ? 'override' : ''}">${escapeHtml(layerInfo.layer)}</span>` : '';

    html += `<div class="block-group-header" onclick="toggleGroup(this)">`;
    html += `<span class="group-chevron">&#9660;</span>`;
    html += `<span class="group-name">${escapeHtml(stem)}</span>`;
    html += `<span class="group-count">${grp.length > 1 ? grp.length + ' types / ' : ''}${totalCount} inst</span>`;
    html += layerHtml;
    html += `</div><div class="block-group-body">`;
    grp.forEach(b => { html += renderBlockItem(b); });
    html += `</div>`;
  });

  container.innerHTML = html;
}

function renderFlatBlocks(container, blocks) {
  const sorted = [...blocks].sort((a, b) => a.name.localeCompare(b.name));
  // Virtual scrolling for large lists (>200 items rendered in chunks)
  if (sorted.length > 200) {
    renderVirtualList(container, sorted);
  } else {
    container.innerHTML = sorted.map(b => renderBlockItem(b)).join('');
  }
}

// Virtual list: renders only visible rows + buffer, re-renders on scroll
function renderVirtualList(container, blocks) {
  const ROW_HEIGHT = 22;
  const BUFFER = 20;
  const totalHeight = blocks.length * ROW_HEIGHT;

  container.innerHTML = '';
  const spacer = document.createElement('div');
  spacer.style.height = totalHeight + 'px';
  spacer.style.position = 'relative';
  container.appendChild(spacer);

  const viewport = container;
  let lastStart = -1;

  function renderVisible() {
    const scrollTop = viewport.scrollTop;
    const viewHeight = viewport.clientHeight;
    const start = Math.max(0, Math.floor(scrollTop / ROW_HEIGHT) - BUFFER);
    const end = Math.min(blocks.length, Math.ceil((scrollTop + viewHeight) / ROW_HEIGHT) + BUFFER);

    if (start === lastStart) return;
    lastStart = start;

    const fragment = document.createDocumentFragment();
    for (let i = start; i < end; i++) {
      const b = blocks[i];
      const div = document.createElement('div');
      div.className = 'block-item' + (state.blockSelection.has(b.name) ? ' selected' : '');
      div.style.position = 'absolute';
      div.style.top = (i * ROW_HEIGHT) + 'px';
      div.style.left = '0';
      div.style.right = '0';
      div.style.height = ROW_HEIGHT + 'px';
      div.onclick = (e) => selectBlock(e, b.name);

      const layerInfo = state.engineRun ? getBlockLayer(b.name) : null;
      const layerHtml = layerInfo
        ? `<span class="block-layer ${layerInfo.isOverride ? 'override' : ''}">${escapeHtml(layerInfo.layer)}</span>`
        : '';
      div.innerHTML = `<span class="block-name">${escapeHtml(b.name)}</span>
        <span class="block-count">${b.count}</span>${layerHtml}`;
      fragment.appendChild(div);
    }

    // Clear old virtual children (keep spacer)
    while (spacer.firstChild) spacer.removeChild(spacer.firstChild);
    spacer.appendChild(fragment);
  }

  viewport.onscroll = renderVisible;
  renderVisible();
}

function renderBlockItem(b) {
  const sel = state.blockSelection.has(b.name) ? ' selected' : '';
  const layerInfo = state.engineRun ? getBlockLayer(b.name) : null;
  const layerHtml = layerInfo
    ? `<span class="block-layer ${layerInfo.isOverride ? 'override' : ''}">${escapeHtml(layerInfo.layer)}</span>`
    : '';
  return `<div class="block-item${sel}" data-block="${escapeAttr(b.name)}" onclick="selectBlock(event, this.dataset.block)">
    <span class="block-name">${escapeHtml(b.name)}</span>
    <span class="block-count">${b.count}</span>
    ${layerHtml}
  </div>`;
}

function toggleGroup(header) {
  const body = header.nextElementSibling;
  const chev = header.querySelector('.group-chevron');
  body.classList.toggle('collapsed');
  if (chev) chev.classList.toggle('collapsed');
}

function applyOverride() {
  const sel = document.getElementById('override-dropdown');
  const layer = sel.value;
  if (!layer) return;
  state.blockSelection.forEach(name => {
    state.overrides[name] = layer;
  });
  sel.value = '';
  renderBlockList();
  log(`Override: ${state.blockSelection.size} block(s) → ${layer}`, 'info');
}

// ─── Rules Tab ───────────────────────────────────────────────────

function setRuleMode(mode) {
  state.ruleMode = mode;
  document.getElementById('mode-specificity').classList.toggle('active', mode === 'specificity');
  document.getElementById('mode-manual').classList.toggle('active', mode === 'manual');
}

function addRule(pattern, layer) {
  const insertIdx = state.rules.length > 0 && state.rules[state.rules.length - 1].pattern === '*'
    ? state.rules.length - 1
    : state.rules.length;
  state.rules.splice(insertIdx, 0, { pattern: pattern || '*new*', layer: layer || 'ARCH - CONTEXT' });
  renderRules();
  return insertIdx;
}

function deleteRule(idx) {
  if (state.rules[idx].pattern === '*' && idx === state.rules.length - 1) return;
  state.rules.splice(idx, 1);
  renderRules();
}

function updateRulePattern(idx, value) {
  state.rules[idx].pattern = value;
}

function updateRuleLayer(idx, value) {
  state.rules[idx].layer = value;
}

function renderRules() {
  const container = document.getElementById('rule-list-container');
  container.innerHTML = state.rules.map((rule, idx) => {
    const isLocked = rule.pattern === '*' && idx === state.rules.length - 1;
    const lockClass = isLocked ? ' locked' : '';
    const layerOptions = state.layerNames.map(ln =>
      `<option value="${escapeAttr(ln)}" ${ln === rule.layer ? 'selected' : ''}>${escapeHtml(ln)}</option>`
    ).join('');

    return `<div class="rule-item${lockClass}" draggable="${!isLocked}" data-idx="${idx}"
                 ondragstart="onRuleDragStart(event, ${idx})" ondragover="onRuleDragOver(event)"
                 ondrop="onRuleDrop(event, ${idx})">
      <span class="rule-drag-handle">${isLocked ? '' : '&#9776;'}</span>
      <input class="rule-pattern" value="${escapeAttr(rule.pattern)}"
             ${isLocked ? 'readonly' : ''}
             onchange="updateRulePattern(${idx}, this.value)">
      <select class="rule-layer-select" onchange="updateRuleLayer(${idx}, this.value)"
              ${isLocked ? 'disabled' : ''}>
        ${layerOptions}
      </select>
      <button class="rule-delete-btn" onclick="deleteRule(${idx})"
              ${isLocked ? 'disabled' : ''}>&times;</button>
    </div>`;
  }).join('');
}

// Rule drag-and-drop
let dragRuleIdx = null;

function onRuleDragStart(event, idx) {
  dragRuleIdx = idx;
  event.dataTransfer.effectAllowed = 'move';
}

function onRuleDragOver(event) {
  event.preventDefault();
  event.dataTransfer.dropEffect = 'move';
}

function onRuleDrop(event, targetIdx) {
  event.preventDefault();
  if (dragRuleIdx === null || dragRuleIdx === targetIdx) return;
  const lastIdx = state.rules.length - 1;
  if (targetIdx === lastIdx && state.rules[lastIdx].pattern === '*') return;
  const [moved] = state.rules.splice(dragRuleIdx, 1);
  state.rules.splice(targetIdx, 0, moved);
  dragRuleIdx = null;
  renderRules();
}

async function findReferenceBlock() {
  log('Pick a reference block in the drawing...', 'info');
  const result = await sendToLisp('elm-pick-block');
  if (result.error || !result.blockName) {
    log(result.error || 'No block selected', 'warning');
    return;
  }
  const name = result.blockName;
  const suggested = '*' + extractStem(name).replace(/[_\s]+/g, '*') + '*';
  const idx = addRule(suggested, 'ARCH - CONTEXT');
  switchTab('rules');
  log(`Rule added from block: ${suggested} — edit pattern and layer as needed`, 'success');

  requestAnimationFrame(() => {
    const container = document.getElementById('rule-list-container');
    const ruleEl = container.children[idx];
    if (ruleEl) {
      ruleEl.scrollIntoView({ block: 'center', behavior: 'smooth' });
      ruleEl.classList.add('highlight-flash');
      setTimeout(() => ruleEl.classList.remove('highlight-flash'), 1500);
      const patInput = ruleEl.querySelector('.rule-pattern');
      if (patInput) patInput.focus();
    }
  });
}

async function saveRuleset() {
  log('Saving ruleset...', 'info');
  const result = await sendToLisp('elm-save-ruleset', { rules: state.rules });
  if (result.status === 'ok') {
    log(`Ruleset saved to: ${result.path}`, 'success');
  } else {
    log(result.error || 'Save cancelled', 'warning');
  }
}

async function loadRuleset() {
  log('Loading ruleset...', 'info');
  const result = await sendToLisp('elm-load-ruleset');
  if (result.status === 'ok' && result.rules) {
    state.rules = result.rules;
    renderRules();
    log(`Loaded ${result.count} rules from: ${result.path}`, 'success');
  } else {
    log(result.error || 'Load cancelled', 'warning');
  }
}

async function exportRulesCsv() {
  log('Exporting rules as CSV...', 'info');
  const result = await sendToLisp('elm-export-rules-csv', { rules: state.rules });
  if (result.status === 'ok') {
    log(`CSV exported to: ${result.path}`, 'success');
  } else {
    log(result.error || 'Export cancelled', 'warning');
  }
}

function loadDefaultRules() {
  fetchConfig('default_rules.json').then(data => {
    if (data && data.rules) {
      state.rules = data.rules;
    } else {
      state.rules = defaultRulesBuiltin();
    }
    renderRules();
    log(`Loaded ${state.rules.length} default rules`, 'success');
  });
}

function defaultRulesBuiltin() {
  return [
    { pattern: '*truss*', layer: 'RIG - TRUSS' },
    { pattern: '*drape*truss*', layer: 'RIG - DRAPETRUSS' },
    { pattern: '*chain*motor*', layer: 'RIG - GENERAL' },
    { pattern: '*hoist*', layer: 'RIG - GENERAL' },
    { pattern: '*rigging*point*', layer: 'RIG - POINTS' },
    { pattern: '*access*hatch*', layer: 'RIG - ACCESSHATCH' },
    { pattern: '*speaker*', layer: 'AV - AUDIO' },
    { pattern: '*subwoofer*', layer: 'AV - AUDIO' },
    { pattern: '*array*', layer: 'AV - AUDIO' },
    { pattern: '*amplifier*', layer: 'AV - AUDIO' },
    { pattern: '*screen*', layer: 'AV - VISION' },
    { pattern: '*projection*', layer: 'AV - VISION' },
    { pattern: '*led*wall*', layer: 'AV - VISION' },
    { pattern: '*floor*pit*', layer: 'AV - FLOORPIT' },
    { pattern: '*luminaire*', layer: 'LX - BARS' },
    { pattern: '*light*fixture*', layer: 'LX - BARS' },
    { pattern: '*lx*bar*', layer: 'LX - BARS' },
    { pattern: '*house*light*', layer: 'LX - HOUSE' },
    { pattern: '*outlet*', layer: 'PWR - GENERAL' },
    { pattern: '*distro*', layer: 'PWR - GENERAL' },
    { pattern: '*powerlock*', layer: 'PWR - GENERAL' },
    { pattern: '*socapex*', layer: 'PWR - GENERAL' },
    { pattern: '*operable*wall*', layer: 'OPWALL - ALL' },
    { pattern: '*partition*', layer: 'OPWALL - ALL' },
    { pattern: '*opwall*storage*', layer: 'OPWALL - STORAGE' },
    { pattern: '*stage*', layer: 'EVT - STAGE' },
    { pattern: '*riser*', layer: 'EVT- SEATS_TPP_RISER' },
    { pattern: '*seat*perma*', layer: 'EVT - SEATS_TPP_PERMA' },
    { pattern: '*seat*', layer: 'EVT - SEATS_TPP_FULL' },
    { pattern: '*sprinkler*', layer: 'FIRE - SERVICES' },
    { pattern: '*fire*', layer: 'FIRE - SERVICES' },
    { pattern: '*', layer: 'ARCH - CONTEXT' },
  ];
}

// ─── Matching Engine (runs entirely in JS — no LISP round-trip) ─

function wcmatch(str, pattern) {
  return pattern.split(',').some(p => wcmatchSingle(str, p.trim()));
}

function wcmatchSingle(str, pattern) {
  let regex = '^';
  let negate = false;
  let i = 0;
  if (pattern.charAt(0) === '~') { negate = true; i = 1; }
  for (; i < pattern.length; i++) {
    const ch = pattern[i];
    switch (ch) {
      case '*': regex += '.*'; break;
      case '?': regex += '.'; break;
      case '#': regex += '\\d'; break;
      case '@': regex += '[a-zA-Z]'; break;
      case '.': regex += '[^a-zA-Z0-9 ]'; break;
      case '`':
        if (i + 1 < pattern.length) { i++; regex += pattern[i].replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
        break;
      case '[': {
        const close = pattern.indexOf(']', i + 1);
        if (close >= 0) {
          let inner = pattern.substring(i + 1, close);
          regex += inner.charAt(0) === '~'
            ? '[^' + inner.substring(1).replace(/[\]\\]/g, '\\$&') + ']'
            : '[' + inner.replace(/[\]\\]/g, '\\$&') + ']';
          i = close;
        } else { regex += '\\['; }
        break;
      }
      default: regex += ch.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    }
  }
  regex += '$';
  try {
    const result = new RegExp(regex, 'i').test(str);
    return negate ? !result : result;
  } catch (_) { return false; }
}

function patternSpecificity(pattern) {
  let count = 0;
  for (let i = 0; i < pattern.length; i++) {
    if (!'*?#@.[]~`'.includes(pattern[i])) count++;
  }
  return count;
}

function matchBlocksToRules(blocks, rules, mode) {
  const assignments = [];
  const unmatched = [];
  for (const block of blocks) {
    let bestLayer = null;
    let bestSpec = -1;
    for (const rule of rules) {
      if (!rule.pattern || !rule.layer) continue;
      if (wcmatch(block.name, rule.pattern)) {
        if (mode === 'manual') {
          if (!bestLayer) bestLayer = rule.layer;
        } else {
          const spec = patternSpecificity(rule.pattern);
          if (spec > bestSpec) { bestLayer = rule.layer; bestSpec = spec; }
        }
      }
    }
    if (bestLayer) {
      assignments.push({ name: block.name, count: block.count, layer: bestLayer });
    } else {
      unmatched.push({ name: block.name, count: block.count });
    }
  }
  return { matched: assignments.length, unmatched: unmatched.length, assignments, unmatchedBlocks: unmatched };
}

// ─── Engine ──────────────────────────────────────────────────────

async function runEngine() {
  const btn = document.getElementById('btn-engine');
  btn.disabled = true;
  btn.textContent = 'Running...';
  log('Fetching blocks from drawing...', 'info');

  const blocksResult = await sendToLisp('elm-get-all-blocks');
  if (blocksResult.error) {
    log(`Error: ${blocksResult.error}`, 'error');
    btn.disabled = false;
    btn.innerHTML = '&#9654; RUN ENGINE';
    return;
  }

  state.blocks = blocksResult.blocks || [];
  log(`Found ${blocksResult.uniqueBlocks} unique blocks (${blocksResult.totalInstances} instances)`, 'info');

  log('Running matching engine...', 'info');
  const engineResult = matchBlocksToRules(state.blocks, state.rules, state.ruleMode);

  state.assignments = engineResult.assignments || [];
  state.unmatched = engineResult.unmatchedBlocks || [];
  state.engineRun = true;
  state.overrides = {};

  document.getElementById('btn-apply').disabled = false;
  document.getElementById('post-engine-bar').classList.add('visible');

  renderBlockList();
  switchTab('blocks');

  log(`Engine complete: ${engineResult.matched} matched, ${engineResult.unmatched} unmatched`, 'success');

  btn.disabled = false;
  btn.innerHTML = '&#9654; RUN ENGINE';
}

// ─── Apply ───────────────────────────────────────────────────────

function buildAppliedMap(assignments, overrides) {
  const map = {};
  (assignments || []).forEach(a => { if (a.name && a.layer) map[a.name] = a.layer; });
  Object.entries(overrides || {}).forEach(([name, layer]) => { map[name] = layer; });
  return map;
}

async function applyToDrawing() {
  const btn = document.getElementById('btn-apply');
  btn.disabled = true;
  btn.textContent = 'Applying...';
  _lastProgressPct = -1;

  const currentMap = buildAppliedMap(state.assignments, state.overrides);
  const diffAssignments = [];
  const diffOverrides = [];

  for (const a of state.assignments) {
    if (!a.name || !a.layer) continue;
    if (state.lastApplied[a.name] === a.layer && !state.overrides[a.name]) continue;
    diffAssignments.push(a);
  }
  for (const [name, layer] of Object.entries(state.overrides)) {
    if (state.lastApplied[name] === layer) continue;
    diffOverrides.push({ name, layer });
  }

  const totalChanges = diffAssignments.length + diffOverrides.length;
  if (totalChanges === 0) {
    log('No changes to apply — all blocks already on correct layers', 'info');
    btn.disabled = false;
    btn.innerHTML = '&#10004; APPLY';
    return;
  }

  log(`Applying ${totalChanges} changed assignment(s)...`, 'info');

  const result = await sendToLisp('elm-apply-layers', {
    assignments: diffAssignments,
    overrides: diffOverrides,
  });

  if (result.error) {
    log(`Apply error: ${result.error}`, 'error');
  } else {
    state.lastApplied = currentMap;
    const skipped = result.skipped || 0;
    log(`Applied: ${result.applied} updated, ${skipped} already correct, ${result.missed} missed`, 'success');
  }

  btn.disabled = false;
  btn.innerHTML = '&#10004; APPLY';
}

// ─── Utilities ───────────────────────────────────────────────────

function escapeHtml(str) {
  if (!str) return '';
  return str.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function escapeAttr(str) {
  if (!str) return '';
  return str.replace(/&/g, '&amp;').replace(/'/g, '&#39;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

// ─── Init ────────────────────────────────────────────────────────

const FALLBACK_LAYER_NAMES = [
  '0', 'ARCH - CONTEXT', 'AV - AUDIO', 'AV - FLOORPIT', 'AV - VISION',
  'AV - VISION_DIVIDED', 'EVT - SEATS_TPP_DIVIDED', 'EVT - SEATS_TPP_FULL',
  'EVT - SEATS_TPP_PERMA', 'EVT - STAGE', 'EVT- SEATS_TPP_RISER',
  'FIRE - SERVICES', 'LX - BARS', 'LX - HOUSE', 'OPWALL - ALL',
  'OPWALL - STORAGE', 'PWR - GENERAL', 'RIG - ACCESSHATCH', 'RIG - DRAPETRUSS',
  'RIG - GENERAL', 'RIG - POINTS', 'RIG - TRUSS',
  'ANNO - ANNOTATION', 'ANNO - 00_GUIDES', 'ANNO - BREAKLINE_HATCH',
  'ANNO - BREAKLINES', 'ANNO - Defpoints', 'ANNO - DIMS',
  'ANNO - GRID HEADS', 'ANNO - GRIDS', 'ANNO - LEVEL_HEADS', 'ANNO - LEVELS',
  'ANNO - TITLEBLOCK_BORDERLINES', 'ANNO - TITLEBLOCK_DRAWINGTITLE_TEXT',
  'FP - CONTEXT', 'RCP - CONTEXT', 'SECTION - BACKGROUND', 'SECTION - FOREGROUND',
];

function init() {
  log('Event Layer Mapper ready', 'info');
}

function populateLayerDropdowns() {
  const override = document.getElementById('override-dropdown');
  override.innerHTML = '<option value="">— Select Layer —</option>' +
    state.layerNames.map(n => `<option value="${escapeAttr(n)}">${escapeHtml(n)}</option>`).join('');
}

// Config loading — uses virtual host mapping (https://elm.local/) when in
// WebView2, falls back to relative paths for standalone testing.
function fetchConfig(filename) {
  const urls = [
    'https://elm.local/config/' + filename,
    '../config/' + filename,
    filename,
  ];
  return urls.reduce((chain, url) =>
    chain.then(data => data || fetch(url).then(r => r.ok ? r.json() : null).catch(() => null)),
    Promise.resolve(null));
}

document.addEventListener('DOMContentLoaded', () => {
  fetchConfig('layer_schema.json').then(data => {
    if (data && data.layers) {
      state.layerNames = data.layers.map(l => l.name);
    } else {
      state.layerNames = [...FALLBACK_LAYER_NAMES];
    }
    populateLayerDropdowns();
  });

  loadDefaultExplodePatterns();
  loadDefaultRules();
  init();
});
