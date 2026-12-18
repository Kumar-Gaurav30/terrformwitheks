'use strict';

const path = require('path');
const express = require('express');
const helmet = require('helmet');

const PORT = Number(process.env.PORT || 8080);
const VERSION = process.env.APP_VERSION || 'dev';

const app = express();
app.disable('x-powered-by');
app.use(helmet());

app.get('/healthz', (_req, res) => res.json({ status: 'ok', version: VERSION }));

app.use(express.static(path.join(__dirname, 'public'), { maxAge: '1h' }));

const server = app.listen(PORT, () => {
  console.log(JSON.stringify({ msg: 'frontend listening', port: PORT, version: VERSION }));
});

process.on('SIGTERM', () => server.close(() => process.exit(0)));
process.on('SIGINT', () => server.close(() => process.exit(0)));
