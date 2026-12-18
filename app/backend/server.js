'use strict';

const express = require('express');
const helmet = require('helmet');
const { MongoClient } = require('mongodb');

const PORT = Number(process.env.PORT || 3000);
const DB_NAME = process.env.DB_NAME || 'appdb';
const VERSION = process.env.APP_VERSION || 'dev';
const CA_FILE = process.env.DOCDB_CA_FILE || '/app/global-bundle.pem';

function log(msg, extra = {}) {
  console.log(JSON.stringify({ ts: new Date().toISOString(), msg, ...extra }));
}

function createClient() {
  // Local development: plain Mongo URI, no TLS.
  if (process.env.MONGO_URI) {
    return new MongoClient(process.env.MONGO_URI, { serverSelectionTimeoutMS: 5000 });
  }

  const { DOCDB_HOST, DOCDB_USERNAME, DOCDB_PASSWORD } = process.env;
  const port = process.env.DOCDB_PORT || '27017';
  if (!DOCDB_HOST || !DOCDB_USERNAME || !DOCDB_PASSWORD) {
    throw new Error('DOCDB_HOST, DOCDB_USERNAME and DOCDB_PASSWORD must be set');
  }

  const user = encodeURIComponent(DOCDB_USERNAME);
  const pass = encodeURIComponent(DOCDB_PASSWORD);
  return new MongoClient(`mongodb://${user}:${pass}@${DOCDB_HOST}:${port}/`, {
    tls: true,
    tlsCAFile: CA_FILE,
    replicaSet: 'rs0',
    readPreference: 'secondaryPreferred',
    retryWrites: false, // DocumentDB does not support retryable writes
    serverSelectionTimeoutMS: 5000,
  });
}

let client = null;
let db = null;

const app = express();
app.disable('x-powered-by');
app.use(helmet());
app.use(express.json({ limit: '10kb' }));

// Liveness: process is up. Readiness: database answers a ping.
app.get('/healthz', (_req, res) => res.json({ status: 'ok' }));

app.get('/readyz', async (_req, res) => {
  try {
    if (!db) throw new Error('db not connected');
    await db.command({ ping: 1 });
    res.json({ status: 'ready' });
  } catch (err) {
    res.status(503).json({ status: 'not ready' });
  }
});

// Used by the pipeline to confirm the new image is serving before DAST runs.
app.get('/api/version', (_req, res) => res.json({ version: VERSION }));

app.get('/api/items', async (_req, res) => {
  if (!db) return res.status(503).json({ error: 'database unavailable' });
  try {
    const items = await db
      .collection('items')
      .find({}, { projection: { name: 1, createdAt: 1 } })
      .sort({ createdAt: -1 })
      .limit(50)
      .toArray();
    return res.json(items);
  } catch (err) {
    log('list items failed', { error: err.message });
    return res.status(500).json({ error: 'internal error' });
  }
});

app.post('/api/items', async (req, res) => {
  if (!db) return res.status(503).json({ error: 'database unavailable' });

  const name = typeof req.body?.name === 'string' ? req.body.name.trim() : '';
  if (!name || name.length > 100) {
    return res.status(400).json({ error: 'name must be 1-100 characters' });
  }

  try {
    const doc = { name, createdAt: new Date() };
    const result = await db.collection('items').insertOne(doc);
    return res.status(201).json({ _id: result.insertedId, ...doc });
  } catch (err) {
    log('create item failed', { error: err.message });
    return res.status(500).json({ error: 'internal error' });
  }
});

async function connectWithRetry() {
  for (;;) {
    try {
      client = createClient();
      await client.connect();
      db = client.db(DB_NAME);
      log('db connected', { db: DB_NAME });
      return;
    } catch (err) {
      log('db connect failed, retrying in 5s', { error: err.message });
      await new Promise((resolve) => setTimeout(resolve, 5000));
    }
  }
}

const server = app.listen(PORT, () => {
  log('backend listening', { port: PORT, version: VERSION });
  connectWithRetry();
});

function shutdown(signal) {
  log('shutting down', { signal });
  server.close(async () => {
    if (client) await client.close();
    process.exit(0);
  });
  setTimeout(() => process.exit(1), 10000).unref();
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
