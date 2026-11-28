import { DatabaseSync } from 'node:sqlite';
import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { serve } from '@hono/node-server';

const db = new DatabaseSync('./india_locations.db', { open: true, readOnly: true });
const app = new Hono();
app.use('*', cors());

const textSearchStmt = db.prepare(`
  SELECT l.rowid AS id, l.name, l.category, l.street, l.locality, l.state, l.postcode, l.lat, l.lng
  FROM locations_fts f
  JOIN locations l ON l.rowid = f.rowid
  WHERE locations_fts MATCH ?
  ORDER BY bm25(locations_fts, 10.0, 6.0, 5.0, 2.0, 4.0) +
           (((l.lat - ?) * (l.lat - ?)) + ((l.lng - ?) * (l.lng - ?))) * 0.5
  LIMIT ?
`);

const reverseStmt = db.prepare(`
  SELECT l.rowid AS id, l.name, l.category, l.street, l.locality, l.state, l.postcode, l.lat, l.lng,
         (((l.lat - ?) * (l.lat - ?)) + ((l.lng - ?) * (l.lng - ?))) AS dist_sq
  FROM locations_rtree r
  JOIN locations l ON l.rowid = r.id
  WHERE r.min_lat BETWEEN ? AND ? AND r.min_lng BETWEEN ? AND ?
  ORDER BY dist_sq ASC, l.priority ASC
  LIMIT 5
`);

const toFts = (raw, prefix) =>
  raw.replace(/[^\p{L}\p{N}\s]/gu, ' ').split(/\s+/).filter(Boolean).map(t => prefix ? `${t}*` : t).join(' ');

// Autocomplete Search: /search?q=zoho+chennai&lat=13.0827&lng=80.2707
app.get('/search', (c) => {
  const fts = toFts((c.req.query('q') || '').trim(), true);
  if (!fts) return c.json({ results: [] });
  const lat = parseFloat(c.req.query('lat') || '13.0827');
  const lng = parseFloat(c.req.query('lng') || '80.2707');
  return c.json({ results: textSearchStmt.all(fts, lat, lat, lng, lng, 15) });
});

// Forward Geocode: /geocode?address=Anna+Salai+Chennai
app.get('/geocode', (c) => {
  const fts = toFts((c.req.query('address') || '').trim(), false);
  if (!fts) return c.json({ result: null });
  const lat = parseFloat(c.req.query('lat') || '13.0827');
  const lng = parseFloat(c.req.query('lng') || '80.2707');
  return c.json({ result: textSearchStmt.all(fts, lat, lat, lng, lng, 1)[0] || null });
});

// Reverse Geocode: /reverse?lat=13.0604&lng=80.2496
app.get('/reverse', (c) => {
  const lat = parseFloat(c.req.query('lat'));
  const lng = parseFloat(c.req.query('lng'));
  if (Number.isNaN(lat) || Number.isNaN(lng)) return c.json({ error: 'lat & lng required' }, 400);

  let nearby = reverseStmt.all(lat, lat, lng, lng, lat - 0.0045, lat + 0.0045, lng - 0.0045, lng + 0.0045);
  if (!nearby.length) {
    nearby = reverseStmt.all(lat, lat, lng, lng, lat - 0.02, lat + 0.02, lng - 0.02, lng + 0.02);
  }
  return c.json({
    lat, lng,
    nearest_company: nearby.find(r => r.category !== 'street' && r.category !== 'address') || null,
    nearest_street: nearby.find(r => r.street || r.category === 'street') || nearby[0] || null,
    all_nearby: nearby
  });
});

app.get('/health', (c) => c.json({ status: 'ok' }));
serve({ fetch: app.fetch, port: Number(process.env.PORT || 3000) });
