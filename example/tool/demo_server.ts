/**
 * Le serveur de la boutique de démonstration (Akwaba Market), en Node 24 :
 *   - sert l'app Flutter compilée pour le web (build/web) ;
 *   - POST /api/livras/session  : crée la session avec la clé secrète, ne renvoie que le jeton court ;
 *   - POST /api/livras/exchange : échange le code de traitement, garde le lieu pour la commande.
 * Il utilise le paquet Node @livras/business (../../../livras-sdk-node).
 *
 *   node tool/demo_server.ts     (après « flutter build web »)
 */
import { createServer, type IncomingMessage } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Livras } from '../../../livras-sdk-node/dist/index.js';

const PORT = Number(process.env.PORT ?? 4302);
const WEB = fileURLToPath(new URL('../build/web/', import.meta.url));

// Clé de test du serveur Livras de démonstration (livras-adresse). Une vraie clé vient de l'environnement.
const livras = new Livras({
  apiKey: process.env.LIVRAS_API_KEY ?? 'livras_test_sk_demo_akwaba_0001',
  baseUrl: process.env.LIVRAS_API ?? 'http://localhost:4300',
});

const TYPES: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.css': 'text/css',
  '.svg': 'image/svg+xml',
};

async function body(req: IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(c as Buffer);
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
  } catch {
    return {};
  }
}

createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', `http://localhost:${PORT}`);
  const json = (status: number, data: unknown) => {
    res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify(data));
  };
  try {
    if (req.method === 'POST' && url.pathname === '/api/livras/session') {
      const s = await livras.addressSessions.create({ return_url: 'akwaba://livras-retour', state: 'panier-1048', mode: 'embedded' });
      return json(200, { session_token: s.session_token });
    }
    if (req.method === 'POST' && url.pathname === '/api/livras/exchange') {
      const code = (await body(req)).code;
      if (typeof code !== 'string') return json(400, { error: 'code manquant' });
      const place = await livras.addressSessions.exchange(code);
      // En vrai : enregistrer place.location_id avec le panier, puis /v1/quotes et /v1/orders au paiement.
      return json(200, {
        label: place.dropoff.label,
        formatted_address: place.dropoff.formatted_address,
        delivery_fee: place.estimate.delivery_fee,
      });
    }
    if (req.method === 'GET') {
      const rel = decodeURIComponent(url.pathname).replace(/^\/+/, '') || 'index.html';
      if (rel.split('/').includes('..')) return json(400, { error: 'chemin refusé' });
      const file = await readFile(WEB + rel).catch(() => readFile(WEB + 'index.html'));
      res.writeHead(200, { 'Content-Type': TYPES[extname(rel)] ?? 'text/html; charset=utf-8', 'Cache-Control': 'no-cache' });
      return res.end(file);
    }
    json(404, { error: 'introuvable' });
  } catch (e) {
    console.error(e);
    json(502, { error: 'Livras ne répond pas' });
  }
}).listen(PORT, () => console.log(`Boutique de démonstration (app Flutter) : http://localhost:${PORT}`));
