#!/bin/bash
# sqlalchemy-crawler.sh

OUTPUT_DIR="/home/harmeet/Desktop/Projects/sweet/.firecrawl"
mkdir -p "$OUTPUT_DIR"

# Crawl SQLAlchemy 2.0 Dialects (comprehensive database support docs)
echo "Crawling SQLAlchemy 2.0 Dialects..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/dialects/" \
  --max-depth 3 \
  --limit 100 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-20-dialects.json"

# Crawl SQLAlchemy 2.0 Core (low-level SQL abstraction)
echo "Crawling SQLAlchemy 2.0 Core..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/core/" \
  --max-depth 3 \
  --limit 150 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-20-core.json"

# Crawl SQLAlchemy 2.1 (latest version overview)
echo "Crawling SQLAlchemy 2.1 docs..."
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/21/" \
  --max-depth 2 \
  --limit 200 \
  --formats markdown,html \
  --output "$OUTPUT_DIR/sqlalchemy-21-docs.json"

echo "Crawling complete! Files saved to $OUTPUT_DIR"
# Crawl specific dialect pages individually for depth
DIALECTS=(
  "postgresql"
  "mysql"
  "sqlite"
  "oracle"
  "mssql"
)

for dialect in "${DIALECTS[@]}"; do
  echo "Crawling $dialect dialect..."
  firecrawl crawl \
    --url "https://docs.sqlalchemy.org/en/20/dialects/$dialect.html" \
    --max-depth 2 \
    --formats markdown \
    --output "$OUTPUT_DIR/sqlalchemy-dialect-$dialect.json"
done

# Crawl Core components separately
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
  echo "Crawling Core: $section..."
  firecrawl crawl \
    --url "https://docs.sqlalchemy.org/en/20/core/$section.html" \
    --max-depth 1 \
    --formats markdown \
    --output "$OUTPUT_DIR/sqlalchemy-core-$section.json"
done

# Maximum quality crawl with all relevant info
firecrawl crawl \
  --url "https://docs.sqlalchemy.org/en/20/" \
  --max-depth 3 \
  --limit 500 \
  --formats markdown,html,links \
  --include-paths "/en/20/dialects/,/en/20/core/" \
  --exclude-paths "/en/20/_sources/,/en/20/_static/" \
  --wait-for-selector "div.document" \
  --screenshot false \
  --timeout 30000 \
  --output "$OUTPUT_DIR/sqlalchemy-20-complete.json"
# Combine all JSON files into categorized structure
cd "$OUTPUT_DIR"

# Create organized directory structure
mkdir -p sqlalchemy/{dialects,core,orm,tutorials}

# Extract and organize by section (requires jq)
jq '.data[] | select(.url | contains("dialects"))' sqlalchemy-20-complete.json > sqlalchemy/dialects/all.json
jq '.data[] | select(.url | contains("core"))' sqlalchemy-20-complete.json > sqlalchemy/core/all.json