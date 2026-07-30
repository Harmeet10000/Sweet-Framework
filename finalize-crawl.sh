#!/bin/bash
# finalize-crawl.sh

OUTPUT_DIR="/home/harmeet/Desktop/Projects/sweet/.firecrawl"

echo "Checking crawl job statuses..."

# Check and wait for crawl jobs to complete
for job_file in "$OUTPUT_DIR"/sqlalchemy-20-*.json; do
  if [ -f "$job_file" ]; then
    job_id=$(jq -r '.data.jobId' "$job_file" 2>/dev/null)
    if [ -n "$job_id" ] && [ "$job_id" != "null" ]; then
      echo "Checking status of job: $job_id"
      firecrawl crawl "$job_id" --status
    fi
  fi
done

echo ""
echo "Organizing downloaded files..."

# Create organized directory structure
cd "$OUTPUT_DIR"
mkdir -p sqlalchemy/{dialects,core,orm,tutorials}

# Move dialect files
mv sqlalchemy-dialect-*.json sqlalchemy/dialects/ 2>/dev/null || true

# Move core files
mv sqlalchemy-core-*.json sqlalchemy/core/ 2>/dev/null || true

# List all files
echo "Files organized in:"
find sqlalchemy -name "*.json" -type f | sort

echo ""
echo "Summary of downloaded content:"
echo "=============================="
echo "Dialects downloaded:"
ls sqlalchemy/dialects/*.json 2>/dev/null | wc -l | xargs echo "  - Count:"
echo ""
echo "Core sections downloaded:"
ls sqlalchemy/core/*.json 2>/dev/null | wc -l | xargs echo "  - Count:"
echo ""
echo "Total files:"
find sqlalchemy -name "*.json" -type f | wc -l | xargs echo "  -"