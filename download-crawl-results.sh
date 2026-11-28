#!/bin/bash
# download-crawl-results.sh

OUTPUT_DIR="/home/harmeet/Desktop/Projects/sweet/.firecrawl"

echo "Downloading completed crawl results..."

# Download the completed crawl data
for job_file in "$OUTPUT_DIR"/sqlalchemy-20-*.json; do
  if [ -f "$job_file" ]; then
    job_id=$(jq -r '.data.jobId' "$job_file" 2>/dev/null)
    if [ -n "$job_id" ] && [ "$job_id" != "null" ]; then
      echo "Downloading results for job: $job_id"
      output_file="${job_file%.json}-data.json"
      firecrawl crawl "$job_id" --wait --output "$output_file"
      echo "Saved to: $output_file"
    fi
  fi
done

echo ""
echo "All downloads completed!"