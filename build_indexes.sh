#!/usr/bin/env bash
set -e

sqlite3 india_locations.db << 'EOF'
CREATE VIRTUAL TABLE locations_fts USING fts5(
    name, street, locality, state, postcode,
    content='locations',
    content_rowid='rowid',
    tokenize='unicode61 remove_diacritics 2'
);
INSERT INTO locations_fts(locations_fts) VALUES('rebuild');
INSERT INTO locations_fts(locations_fts) VALUES('optimize');

CREATE VIRTUAL TABLE locations_rtree USING rtree(
    id, min_lat, max_lat, min_lng, max_lng
);
INSERT INTO locations_rtree (id, min_lat, max_lat, min_lng, max_lng)
SELECT rowid, lat, lat, lng, lng FROM locations;

PRAGMA journal_mode = OFF;
VACUUM;
EOF
