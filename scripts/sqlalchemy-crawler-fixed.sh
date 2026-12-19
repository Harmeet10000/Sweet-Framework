#!/bin/bash
# sqlalchemy-crawler-fixed.sh

# Override the project-local cache with FIRECRAWL_OUTPUT_DIR.
PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
OUTPUT_DIR="${FIRECRAWL_OUTPUT_DIR:-$PROJECT_ROOT/.firecrawl}"
mkdir -p "$OUTPUT_DIR"

echo "Starting SQLAlchemy documentation crawl..."

# Crawl SQLAlchemy 2.0 Dialects
echo "Crawling SQLAlchemy 2.0 Dialects..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/dialects/" \
  --max-depth 3 \
  --limit 100 \
  --output "$OUTPUT_DIR/sqlalchemy-20-dialects.json"

# Crawl SQLAlchemy 2.0 Core
echo "Crawling SQLAlchemy 2.0 Core..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/core/" \
  --max-depth 3 \
  --limit 150 \
  --output "$OUTPUT_DIR/sqlalchemy-20-core.json"

# Crawl SQLAlchemy 2.1
echo "Crawling SQLAlchemy 2.1 docs..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/21/" \
  --max-depth 2 \
  --limit 200 \
  --output "$OUTPUT_DIR/sqlalchemy-21-docs.json"

echo "Crawling complete! Files saved to $OUTPUT_DIR"

# Scrape specific dialect pages individually for depth
DIALECTS=(
  "postgresql"
  "mysql"
  "sqlite"
  "oracle"
  "mssql"
)

for dialect in "${DIALECTS[@]}"; do
  echo "Scraping $dialect dialect..."
  firecrawl scrape \
    --url "https://docs.sqlalchemy.org/en/20/dialects/$dialect.html" \
    --format markdown \
    --output "$OUTPUT_DIR/sqlalchemy-dialect-$dialect.json"
done

# Scrape Core components separately
CORE_SECTIONS=(
  "schema"
  "engines"
  "connections"
  "types"
  "metadata"
  "reflection"
  "constraints"
)

for section in "${CORE_SECTIONS[@]}"; do
  echo "Scraping Core: $section..."
  firecrawl scrape \
    --url "https://docs.sqlalchemy.org/en/20/core/$section.html" \
    --format markdown \
    --output "$OUTPUT_DIR/sqlalchemy-core-$section.json"
done

# Maximum quality crawl with all relevant info
echo "Running comprehensive crawl..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/" \
  --max-depth 3 \
  --limit 500 \
  --include-paths "/en/20/dialects/,/en/20/core/" \
  --exclude-paths "/en/20/_sources/,/en/20/_static/" \
  --output "$OUTPUT_DIR/sqlalchemy-20-complete.json"

echo "All crawling operations completed!"
