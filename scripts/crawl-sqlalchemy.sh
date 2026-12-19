#!/bin/bash
# SQLAlchemy Documentation Crawler

set -e
# Override the project-local cache with FIRECRAWL_OUTPUT_DIR.
PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
OUTPUT_DIR="${FIRECRAWL_OUTPUT_DIR:-$PROJECT_ROOT/.firecrawl}"
mkdir -p "$OUTPUT_DIR"

echo "Starting SQLAlchemy documentation crawl..."

# Crawl SQLAlchemy 2.0 Dialects
echo "[1/3] Crawling Dialects..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/dialects/" \
  --max-depth 3 \
  --limit 100 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-20-dialects.json"

# Crawl SQLAlchemy 2.0 Core
echo "[2/3] Crawling Core..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/core/" \
  --max-depth 3 \
  --limit 150 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-20-core.json"

# Crawl SQLAlchemy 2.1
echo "[3/3] Crawling SQLAlchemy 2.1..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/21/" \
  --max-depth 2 \
  --limit 200 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-21-docs.json"

echo "Crawling complete! Files saved to $OUTPUT_DIR"
ls -lh "$OUTPUT_DIR"/sqlalchemy-*.json
