INSTALL spatial; LOAD spatial;
INSTALL httpfs;  LOAD httpfs;
INSTALL sqlite;  LOAD sqlite;

SET s3_region='us-west-2';
ATTACH 'india_locations.db' AS out_db (TYPE SQLITE);

CREATE TEMP TABLE raw_india (
    name VARCHAR, category VARCHAR, street VARCHAR,
    locality VARCHAR, state VARCHAR, postcode VARCHAR,
    lat DOUBLE, lng DOUBLE, priority INTEGER
);

-- 1. Companies, IT Parks, Offices & Verified POIs (India)
INSERT INTO raw_india
SELECT
    names.primary AS name,
    COALESCE(categories.primary, 'company') AS category,
    COALESCE(addresses.freeform, '') AS street,
    COALESCE(addresses.locality, '') AS locality,
    COALESCE(addresses.region, '') AS state,
    COALESCE(addresses.postcode, '') AS postcode,
    ROUND(ST_Y(geometry), 6) AS lat,
    ROUND(ST_X(geometry), 6) AS lng,
    1 AS priority
FROM read_parquet('s3://overturemaps-us-west-2/release/__RELEASE__/theme=places/type=place/*.parquet', filename=true, hive_partitioning=1)
WHERE bbox.xmin BETWEEN 68.0 AND 97.5
  AND bbox.ymin BETWEEN 6.5 AND 37.5
  AND addresses.country = 'IN'
  AND names.primary IS NOT NULL
  AND confidence >= 0.65;

-- 2. Exact Street Addresses & Door Numbers (India)
INSERT INTO raw_india
SELECT
    TRIM(CONCAT_WS(' ', number, street)) AS name,
    'address' AS category,
    COALESCE(street, '') AS street,
    COALESCE(address_levels.value, '') AS locality,
    COALESCE(address_levels.value, '') AS state,
    COALESCE(postcode, '') AS postcode,
    ROUND(ST_Y(geometry), 6) AS lat,
    ROUND(ST_X(geometry), 6) AS lng,
    2 AS priority
FROM read_parquet('s3://overturemaps-us-west-2/release/__RELEASE__/theme=addresses/type=address/*.parquet', filename=true, hive_partitioning=1)
WHERE bbox.xmin BETWEEN 68.0 AND 97.5
  AND bbox.ymin BETWEEN 6.5 AND 37.5
  AND country = 'IN'
  AND street IS NOT NULL;

-- 3. Named Streets & Roads (India)
INSERT INTO raw_india
SELECT
    names.primary AS name,
    COALESCE(class, 'street') AS category,
    names.primary AS street,
    '' AS locality, '' AS state, '' AS postcode,
    ROUND(ST_Y(ST_Centroid(geometry)), 6) AS lat,
    ROUND(ST_X(ST_Centroid(geometry)), 6) AS lng,
    3 AS priority
FROM read_parquet('s3://overturemaps-us-west-2/release/__RELEASE__/theme=transportation/type=segment/*.parquet', filename=true, hive_partitioning=1)
WHERE bbox.xmin BETWEEN 68.0 AND 97.5
  AND bbox.ymin BETWEEN 6.5 AND 37.5
  AND subtype = 'road'
  AND names.primary IS NOT NULL
  AND class IN ('motorway', 'trunk', 'primary', 'secondary', 'tertiary', 'residential');

-- 4. Deduplicate & Write to SQLite
CREATE TABLE out_db.locations AS
SELECT
    ROW_NUMBER() OVER (ORDER BY priority ASC, name ASC) AS rowid,
    name, category, street, locality, state, postcode, lat, lng, priority
FROM (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY LOWER(name), ROUND(lat, 4), ROUND(lng, 4)
               ORDER BY priority ASC
           ) AS rn
    FROM raw_india
)
WHERE rn = 1;

DETACH out_db;
