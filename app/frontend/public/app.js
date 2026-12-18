'use strict';

const list = document.getElementById('items');
const statusEl = document.getElementById('status');
const form = document.getElementById('add-form');
const input = document.getElementById('name');

function setStatus(text) {
  statusEl.textContent = text;
}

async function loadItems() {
  try {
    const res = await fetch('/api/items');
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const items = await res.json();
    list.replaceChildren(
      ...items.map((item) => {
        const li = document.createElement('li');
        li.textContent = item.name; // textContent: never innerHTML
        return li;
      })
    );
    setStatus(items.length ? '' : 'No items yet.');
  } catch (err) {
    setStatus(`Could not load items (${err.message}).`);
  }
}

async function loadVersion() {
  try {
    const res = await fetch('/api/version');
    const body = await res.json();
    document.getElementById('version').textContent = String(body.version).slice(0, 7);
  } catch (_err) {
    document.getElementById('version').textContent = 'unknown';
  }
}

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  const name = input.value.trim();
  if (!name) return;
  try {
    const res = await fetch('/api/items', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ name }),
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    input.value = '';
    await loadItems();
  } catch (err) {
    setStatus(`Could not add item (${err.message}).`);
  }
});

loadItems();
loadVersion();
