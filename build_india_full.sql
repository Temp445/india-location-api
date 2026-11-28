
-- ============================================================
-- INDIA LOCATION DATABASE BUILDER
-- Overture Maps Release: Dynamic (__RELEASE__)
-- Schema: Overture v2.0.0
-- Output: india_locations.db
-- ============================================================

INSTALL spatial;
LOAD spatial;

INSTALL httpfs;
LOAD httpfs;

INSTALL sqlite;
LOAD sqlite;

SET s3_region = 'us-west-2';

-- Attach SQLite database
ATTACH 'india_locations.db' AS out_db (TYPE SQLITE);

-- Remove existing output table when rebuilding
DROP TABLE IF EXISTS out_db.locations;

-- ============================================================
-- RAW INDIA LOCATION TABLE
-- ============================================================

CREATE TEMP TABLE raw_india (
    name VARCHAR,
    category VARCHAR,
    street VARCHAR,
    locality VARCHAR,
    state VARCHAR,
    postcode VARCHAR,
    lat DOUBLE,
    lng DOUBLE,
    priority INTEGER
);

-- ============================================================
-- 1. PLACES: COMPANIES, OFFICES, IT PARKS AND POIs
-- ============================================================

INSERT INTO raw_india
SELECT
    names.primary AS name,

    COALESCE(
        basic_category,
        taxonomy.primary,
        'place'
    ) AS category,

    COALESCE(addresses[1].freeform, '') AS street,

    COALESCE(addresses[1].locality, '') AS locality,

    COALESCE(addresses[1].region, '') AS state,

    COALESCE(addresses[1].postcode, '') AS postcode,

    ROUND(ST_Y(geometry), 6) AS lat,

    ROUND(ST_X(geometry), 6) AS lng,

    1 AS priority

FROM read_parquet(
    's3://overturemaps-us-west-2/release/__RELEASE__/theme=places/type=place/*.parquet',
    filename = true,
    hive_partitioning = 1
)

WHERE

    -- India geographic bounding box
    bbox.xmax >= 68.0
    AND bbox.xmin <= 97.5
    AND bbox.ymax >= 6.5
    AND bbox.ymin <= 37.5

    -- Correct Overture address-array access
    AND addresses[1].country = 'IN'

    -- Valid place name
    AND names.primary IS NOT NULL
    AND TRIM(names.primary) <> ''

    -- Confidence threshold
    AND confidence >= 0.65

    -- Valid point geometry
    AND geometry IS NOT NULL;


-- ============================================================
-- 2. ADDRESSES: HOUSE NUMBERS AND STREET ADDRESSES
-- ============================================================

INSERT INTO raw_india
SELECT

    TRIM(
        CONCAT_WS(
            ' ',
            NULLIF(number, ''),
            NULLIF(street, ''),
            NULLIF(unit, '')
        )
    ) AS name,

    'address' AS category,

    COALESCE(street, '') AS street,

    -- Address levels are ordered from general to specific.
    -- Last level is used as the locality candidate.
    COALESCE(
        list_extract(address_levels, -1).value,
        ''
    ) AS locality,

    -- First level is used as the state/region candidate.
    COALESCE(
        list_extract(address_levels, 1).value,
        ''
    ) AS state,

    COALESCE(postcode, '') AS postcode,

    ROUND(ST_Y(geometry), 6) AS lat,

    ROUND(ST_X(geometry), 6) AS lng,

    2 AS priority

FROM read_parquet(
    's3://overturemaps-us-west-2/release/__RELEASE__/theme=addresses/type=address/*.parquet',
    filename = true,
    hive_partitioning = 1
)

WHERE

    -- India geographic bounding box
    bbox.xmax >= 68.0
    AND bbox.xmin <= 97.5
    AND bbox.ymax >= 6.5
    AND bbox.ymin <= 37.5

    -- India country filter
    AND country = 'IN'

    -- Require a street name
    AND street IS NOT NULL
    AND TRIM(street) <> ''

    -- Valid geometry
    AND geometry IS NOT NULL;


-- ============================================================
-- 3. TRANSPORTATION: NAMED STREETS AND ROADS
-- ============================================================

INSERT INTO raw_india
SELECT

    names.primary AS name,

    COALESCE(class, 'street') AS category,

    names.primary AS street,

    '' AS locality,

    '' AS state,

    '' AS postcode,

    ROUND(
        ST_Y(ST_Centroid(geometry)),
        6
    ) AS lat,

    ROUND(
        ST_X(ST_Centroid(geometry)),
        6
    ) AS lng,

    3 AS priority

FROM read_parquet(
    's3://overturemaps-us-west-2/release/__RELEASE__/theme=transportation/type=segment/*.parquet',
    filename = true,
    hive_partitioning = 1
)

WHERE

    -- Road segments only
    subtype = 'road'

    -- India geographic bounding box overlap
    AND bbox.xmax >= 68.0
    AND bbox.xmin <= 97.5
    AND bbox.ymax >= 6.5
    AND bbox.ymin <= 37.5

    -- Named roads only
    AND names.primary IS NOT NULL
    AND TRIM(names.primary) <> ''

    -- Selected road classes
    AND class IN (
        'motorway',
        'trunk',
        'primary',
        'secondary',
        'tertiary',
        'residential'
    )

    AND geometry IS NOT NULL;


-- ============================================================
-- 4. DEDUPLICATION AND SQLITE DATABASE CREATION
-- ============================================================

CREATE TABLE out_db.locations AS

SELECT

    ROW_NUMBER() OVER (
        ORDER BY priority ASC, name ASC
    ) AS rowid,

    name,
    category,
    street,
    locality,
    state,
    postcode,
    lat,
    lng,
    priority

FROM (

    SELECT

        *,

        ROW_NUMBER() OVER (

            PARTITION BY
                LOWER(TRIM(name)),
                ROUND(lat, 4),
                ROUND(lng, 4)

            ORDER BY
                priority ASC

        ) AS rn

    FROM raw_india

    WHERE
        name IS NOT NULL
        AND TRIM(name) <> ''
        AND lat IS NOT NULL
        AND lng IS NOT NULL

) deduplicated

WHERE rn = 1;


-- ============================================================
-- 5. DATABASE VALIDATION
-- ============================================================

SELECT
    COUNT(*) AS total_locations,
    COUNT(DISTINCT category) AS total_categories
FROM out_db.locations;

SELECT
    category,
    COUNT(*) AS total
FROM out_db.locations
GROUP BY category
ORDER BY total DESC;

-- ============================================================
-- 6. CLOSE DATABASE
-- ============================================================

DETACH out_db;

-- BUILD COMPLETED
