#!/bin/sh
# Joins the shared email code and the server into one file for Cloudflare.
cd "$(dirname "$0")/.." && { cat server/checker.js; grep -v '^if(typeof module' core.js; } > server/worker.js && sha256sum server/worker.js
