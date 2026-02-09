#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════════
# Moodle PDF Scraper/Spider v3.4.0
# ═══════════════════════════════════════════════════════════════════════════════
# Usage:
#   Scraper mode: ./moodle.sh scrape <domain> <module> [start_lek] [end_lek]
#   Spider mode:  ./moodle.sh spider <domain> <course_id>
#
# Prerequisites:
#   - Export cookies using browser extension "Get cookies.txt LOCALLY"
#   - Save as cookies.txt in script directory
#   - wkhtmltopdf installed for HTML-to-PDF conversion
# ═══════════════════════════════════════════════════════════════════════════════

set -euo pipefail

COOKIE_FILE="cookies.txt"
OUTPUT_DIR="downloads"

# ─────────────────────────────────────────────
# Logging
# ─────────────────────────────────────────────
log()     { echo -e "\e[32m[+]\e[0m $*"; }
warn()    { echo -e "\e[33m[!]\e[0m $*"; }
error()   { echo -e "\e[31m[✗]\e[0m $*" >&2; }
verbose() { echo -e "\e[34m[~]\e[0m $*" >&2; }

# ─────────────────────────────────────────────
# Dependency check
# ─────────────────────────────────────────────
check_dependencies() {
    local missing=()

    if ! command -v curl &>/dev/null; then
        missing+=("curl")
    fi

    if ! command -v wkhtmltopdf &>/dev/null; then
        missing+=("wkhtmltopdf")
    fi

    if [[ ${#missing[@]} -gt 0 ]]; then
        error "Missing dependencies: ${missing[*]}"
        error "Install with: sudo apt install ${missing[*]}"
        exit 1
    fi

    verbose "All dependencies found"
}

# ─────────────────────────────────────────────
# Filename sanitization
# ─────────────────────────────────────────────
sanitize_filename() {
    local name="$1"
    # Remove/replace problematic characters
    name="${name//[:\/\\]/_}"
    name="${name//[<>|?*\"]/_}"
    # Collapse "_ " and " _" into just "_"
    name=$(echo "$name" | sed 's/_ /_/g; s/ _/_/g')
    # Collapse multiple underscores/spaces
    name=$(echo "$name" | sed 's/__*/_/g; s/  */ /g; s/^[_ ]*//; s/[_ ]*$//')
    # Trim length
    if [[ ${#name} -gt 200 ]]; then
        name="${name:0:200}"
    fi
    echo "$name"
}

# ─────────────────────────────────────────────
# Cookie conversion for wkhtmltopdf
# ─────────────────────────────────────────────
get_wkhtmltopdf_cookie_args() {
    local domain="$1"
    local cookie_args=""

    if [[ ! -f "$COOKIE_FILE" ]]; then
        echo ""
        return
    fi

    while IFS=$'\t' read -r c_domain c_flag c_path c_secure c_expiry c_name c_value; do
        [[ "$c_domain" =~ ^#.*$ || -z "$c_domain" ]] && continue
        if [[ "$c_domain" == *"$domain"* || "$domain" == *"${c_domain#.}"* ]]; then
            cookie_args+=" --cookie $(printf '%q' "$c_name") $(printf '%q' "$c_value")"
        fi
    done < "$COOKIE_FILE"

    echo "$cookie_args"
}

# ─────────────────────────────────────────────
# Core HTTP functions
# ─────────────────────────────────────────────

fetch() {
    local url="$1"
    verbose "FETCH: $url"
    curl -s -L -b "$COOKIE_FILE" "$url"
}

http_code() {
    local url="$1"
    local code
    code=$(curl -s -o /dev/null -w "%{http_code}" -b "$COOKIE_FILE" "$url")
    verbose "HTTP $code: $url"
    echo "$code"
}

get_headers() {
    local url="$1"
    curl -sI -L -b "$COOKIE_FILE" "$url"
}

# ─────────────────────────────────────────────
# Get Content-Type of URL (HEAD request only)
# ─────────────────────────────────────────────
get_content_type() {
    local url="$1"
    local content_type
    content_type=$(curl -sI -L -b "$COOKIE_FILE" "$url" | grep -i "^content-type:" | tail -1 | sed 's/^[^:]*: *//; s/;.*//' | tr -d '\r\n')
    echo "$content_type"
}

# ─────────────────────────────────────────────
# Get filename from Content-Disposition header
# ─────────────────────────────────────────────
get_filename_from_headers() {
    local url="$1"
    local headers
    headers=$(curl -sI -L -b "$COOKIE_FILE" "$url")
    local filename
    # Try to extract filename from Content-Disposition
    filename=$(echo "$headers" | grep -i "^content-disposition:" | sed -n 's/.*filename="\?\([^"]*\)"\?.*/\1/p' | tr -d '\r\n' || true)
    if [[ -z "$filename" ]]; then
        filename=$(basename "$url" | sed 's/?.*//')
    fi
    echo "$filename"
}

# ─────────────────────────────────────────────
# Follow URL module redirect to get final URL
# ─────────────────────────────────────────────
get_final_url() {
    local url="$1"

    # For mod/url links, add redirect=1 to trigger HTTP redirect
    if [[ "$url" == *"mod/url/view.php"* && "$url" != *"redirect=1"* ]]; then
        if [[ "$url" == *"?"* ]]; then
            url="${url}&redirect=1"
        else
            url="${url}?redirect=1"
        fi
    fi

    # Get final URL after all redirects
    local final_url
    final_url=$(curl -sI -L -b "$COOKIE_FILE" -o /dev/null -w "%{url_effective}" "$url")
    echo "$final_url"
}

# ─────────────────────────────────────────────
# HTML to PDF conversion
# ─────────────────────────────────────────────
html_to_pdf() {
    local url="$1"
    local dest_dir="$2"
    local filename="$3"
    local domain="$4"

    filename=$(sanitize_filename "$filename")
    [[ "$filename" != *.pdf ]] && filename="${filename}.pdf"

    local dest_path="${dest_dir}/${filename}"

    # Handle collision
    if [[ -f "$dest_path" ]]; then
        local base="${filename%.pdf}"
        local counter=1
        while [[ -f "${dest_dir}/${base}_${counter}.pdf" ]]; do
            counter=$((counter + 1))
        done
        filename="${base}_${counter}.pdf"
        dest_path="${dest_dir}/${filename}"
    fi

    local cookie_args
    cookie_args=$(get_wkhtmltopdf_cookie_args "$domain")

    verbose "Converting to PDF: $url -> $dest_path"

    local tmp_pdf
    tmp_pdf=$(mktemp --suffix=.pdf)

    local cmd="wkhtmltopdf --quiet --enable-local-file-access"
    cmd+=" --encoding UTF-8"
    cmd+=" --page-size A4"
    cmd+=" --margin-top 10mm --margin-bottom 10mm"
    cmd+=" --margin-left 10mm --margin-right 10mm"
    cmd+="$cookie_args"
    cmd+=" '$url' '$tmp_pdf'"

    if eval "$cmd" 2>/dev/null; then
        if [[ -s "$tmp_pdf" ]]; then
            mv "$tmp_pdf" "$dest_path"
            log "      Created PDF: $filename"
            return 0
        else
            warn "wkhtmltopdf created empty file: $filename"
            rm -f "$tmp_pdf"
            return 1
        fi
    else
        warn "wkhtmltopdf failed for: $url"
        rm -f "$tmp_pdf"
        return 1
    fi
}

# ─────────────────────────────────────────────
# Download PDF with verification
# ─────────────────────────────────────────────
download_pdf() {
    local url="$1"
    local dest_dir="$2"
    local filename="${3:-}"

    if [[ -z "$filename" ]]; then
        filename=$(get_filename_from_headers "$url")
    fi

    local tmp_file
    tmp_file=$(mktemp)
    local http_status

    http_status=$(curl -s -L -b "$COOKIE_FILE" -w "%{http_code}" -o "$tmp_file" "$url")

    if [[ "$http_status" != "200" ]]; then
        warn "Download failed (HTTP $http_status): $filename"
        rm -f "$tmp_file"
        return 1
    fi

    if [[ ! -s "$tmp_file" ]]; then
        warn "Downloaded empty file: $filename"
        rm -f "$tmp_file"
        return 1
    fi

    # Verify PDF magic bytes
    if ! head -c 4 "$tmp_file" | grep -q '%PDF'; then
        warn "Not a valid PDF: $filename"
        rm -f "$tmp_file"
        return 1
    fi

    filename=$(sanitize_filename "$filename")
    [[ "$filename" != *.pdf ]] && filename="${filename}.pdf"

    # Handle collision
    if [[ -f "${dest_dir}/${filename}" ]]; then
        local base="${filename%.pdf}"
        local counter=1
        while [[ -f "${dest_dir}/${base}_${counter}.pdf" ]]; do
            counter=$((counter + 1))
        done
        filename="${base}_${counter}.pdf"
    fi

    mv "$tmp_file" "${dest_dir}/${filename}"
    log "      Downloaded: $filename"
    return 0
}

# ─────────────────────────────────────────────
# Download ZIP file
# ─────────────────────────────────────────────
download_zip() {
    local url="$1"
    local dest_dir="$2"
    local filename="${3:-}"

    if [[ -z "$filename" ]]; then
        filename=$(get_filename_from_headers "$url")
    fi

    local tmp_file
    tmp_file=$(mktemp)
    local http_status

    http_status=$(curl -s -L -b "$COOKIE_FILE" -w "%{http_code}" -o "$tmp_file" "$url")

    if [[ "$http_status" != "200" ]]; then
        warn "Download failed (HTTP $http_status): $filename"
        rm -f "$tmp_file"
        return 1
    fi

    if [[ ! -s "$tmp_file" ]]; then
        warn "Downloaded empty file: $filename"
        rm -f "$tmp_file"
        return 1
    fi

    # Verify ZIP magic bytes (PK)
    if ! head -c 2 "$tmp_file" | grep -q 'PK'; then
        warn "Not a valid ZIP: $filename"
        rm -f "$tmp_file"
        return 1
    fi

    filename=$(sanitize_filename "$filename")
    [[ "$filename" != *.zip ]] && filename="${filename}.zip"

    # Handle collision
    if [[ -f "${dest_dir}/${filename}" ]]; then
        local base="${filename%.zip}"
        local counter=1
        while [[ -f "${dest_dir}/${base}_${counter}.zip" ]]; do
            counter=$((counter + 1))
        done
        filename="${base}_${counter}.zip"
    fi

    mv "$tmp_file" "${dest_dir}/${filename}"
    log "      Downloaded ZIP: $filename"
    return 0
}

# ─────────────────────────────────────────────
# Extract page title from HTML
# ─────────────────────────────────────────────
extract_title() {
    local html="$1"
    local title

    # Use grep -o with sed instead of PCRE lookbehind
    title=$(echo "$html" | grep -o '<title>[^<]*</title>' | head -1 | sed 's/<title>//; s/<\/title>//' || true)
    title="${title% | Moodle*}"
    title="${title%: *}"
    title=$(echo "$title" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    echo "$title"
}

# ─────────────────────────────────────────────
# Extract section name from Moodle section HTML
# ─────────────────────────────────────────────
extract_section_name() {
    local html="$1"
    local name=""

    # FIRST: Try single-section-title (when viewing a specific section)
    name=$(echo "$html" | grep -o '<span[^>]*class="[^"]*single-section-title[^"]*"[^>]*>[^<]*</span>' | head -1 | sed 's/<[^>]*>//g' || true)

    # Try without span wrapper (just the class content)
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o 'single-section-title[^>]*>[^<]*<' | head -1 | sed 's/.*>//; s/<$//' || true)
    fi

    # Try .sectionname class (course overview page)
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o 'class="sectionname"[^>]*>[^<]*<' | head -1 | sed 's/.*>//; s/<$//' || true)
    fi

    # Try sectionname span
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o '<span[^>]*sectionname[^>]*>[^<]*</span>' | head -1 | sed 's/<[^>]*>//g' || true)
    fi

    # Try h3.sectionname
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o '<h3[^>]*>[^<]*</h3>' | head -1 | sed 's/<[^>]*>//g' || true)
    fi

    # Try h2.sectionname
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o '<h2[^>]*class="sectionname"[^>]*>[^<]*</h2>' | head -1 | sed 's/<[^>]*>//g' || true)
    fi

    # Try aria-label on section
    if [[ -z "$name" ]]; then
        name=$(echo "$html" | grep -o 'aria-label="[^"]*"' | head -1 | sed 's/aria-label="//; s/"$//' || true)
    fi

    # Clean up
    name=$(echo "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    echo "$name"
}

# ─────────────────────────────────────────────
# Parse section title to extract LEK number and title
# Handles formats like "LEKTION 2 | PowerShell"
# ─────────────────────────────────────────────
parse_section_title() {
    local raw_title="$1"
    local fallback_num="$2"
    local lek_num=""
    local lek_title=""

    # Pattern: "LEKTION N | Title" or "Lektion N | Title"
    if [[ "$raw_title" =~ ^[Ll][Ee][Kk][Tt][Ii][Oo][Nn][[:space:]]*([0-9]+)[[:space:]]*\|[[:space:]]*(.+)$ ]]; then
        lek_num="${BASH_REMATCH[1]}"
        lek_title="${BASH_REMATCH[2]}"
    # Pattern: "LEKTION N: Title"
    elif [[ "$raw_title" =~ ^[Ll][Ee][Kk][Tt][Ii][Oo][Nn][[:space:]]*([0-9]+)[[:space:]]*:[[:space:]]*(.+)$ ]]; then
        lek_num="${BASH_REMATCH[1]}"
        lek_title="${BASH_REMATCH[2]}"
    # Pattern: "LEKTION N - Title"
    elif [[ "$raw_title" =~ ^[Ll][Ee][Kk][Tt][Ii][Oo][Nn][[:space:]]*([0-9]+)[[:space:]]*-[[:space:]]*(.+)$ ]]; then
        lek_num="${BASH_REMATCH[1]}"
        lek_title="${BASH_REMATCH[2]}"
    # Pattern: Just "LEKTION N"
    elif [[ "$raw_title" =~ ^[Ll][Ee][Kk][Tt][Ii][Oo][Nn][[:space:]]*([0-9]+)$ ]]; then
        lek_num="${BASH_REMATCH[1]}"
        lek_title=""
    else
        # No pattern match - use fallback
        lek_num="$fallback_num"
        lek_title="$raw_title"
    fi

    # Output: "num|title"
    echo "${lek_num}|${lek_title}"
}

# ─────────────────────────────────────────────
# Extract module code from filename pattern
# ─────────────────────────────────────────────
extract_module_code() {
    local filename="$1"
    local code=""

    # Pattern: SYS2K_Lektion1_LE1.pdf or Modul_Ordner_SYS2K.zip
    if [[ "$filename" =~ ^([A-Z0-9]+)_[Ll]ektion ]]; then
        code="${BASH_REMATCH[1]}"
    elif [[ "$filename" =~ Modul_Ordner_([A-Z0-9]+)\.zip ]]; then
        code="${BASH_REMATCH[1]}"
    elif [[ "$filename" =~ ^([A-Z]{2,}[0-9]+[A-Z]*)_ ]]; then
        code="${BASH_REMATCH[1]}"
    fi

    echo "$code"
}

# ─────────────────────────────────────────────
# Parse section number from URL
# ─────────────────────────────────────────────
parse_section_number() {
    local url="$1"

    if [[ "$url" =~ section=([0-9]+) ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo ""
    fi
}

# ─────────────────────────────────────────────
# Parse LEK number from filename
# ─────────────────────────────────────────────
parse_lek_from_filename() {
    local filename="$1"

    if [[ "$filename" =~ [Ll]ektion([0-9]+) ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo ""
    fi
}

# ─────────────────────────────────────────────
# Extract LE title from page HTML
# ─────────────────────────────────────────────
extract_le_title() {
    local html="$1"
    local title=""

    # Try page title first
    title=$(echo "$html" | grep -o '<title>[^<]*</title>' | head -1 | sed 's/<title>//; s/<\/title>//' || true)

    # Remove Moodle suffix
    title="${title% | Moodle*}"

    # Try h2 heading
    if [[ -z "$title" || "$title" == "Kurs"* ]]; then
        title=$(echo "$html" | grep -o '<h2[^>]*>[^<]*</h2>' | head -1 | sed 's/<[^>]*>//g' || true)
    fi

    # Clean up
    title=$(echo "$title" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    echo "$title"
}

# ─────────────────────────────────────────────
# Parse LE title to extract LE number and description
# Handles formats like "SYS2K: LE 1 - Description"
# ─────────────────────────────────────────────
parse_le_title() {
    local raw_title="$1"
    local module_code="$2"
    local le_num=""
    local le_desc=""
    local clean_title="$raw_title"

    # Remove module code prefix if present (e.g., "SYS2K: " or "SYS2K - ")
    if [[ -n "$module_code" ]]; then
        clean_title=$(echo "$clean_title" | sed -E "s/^${module_code}[[:space:]]*[:|-][[:space:]]*//i")
    fi

    # Pattern: "LE N - Description" or "LE N: Description"
    if [[ "$clean_title" =~ ^[Ll][Ee][[:space:]]*([0-9]+)[[:space:]]*[-:|][[:space:]]*(.+)$ ]]; then
        le_num="${BASH_REMATCH[1]}"
        le_desc="${BASH_REMATCH[2]}"
    # Pattern: "Lerneinheit N - Description"
    elif [[ "$clean_title" =~ ^[Ll]erneinheit[[:space:]]*([0-9]+)[[:space:]]*[-:|][[:space:]]*(.+)$ ]]; then
        le_num="${BASH_REMATCH[1]}"
        le_desc="${BASH_REMATCH[2]}"
    # Pattern: Just "LE N"
    elif [[ "$clean_title" =~ ^[Ll][Ee][[:space:]]*([0-9]+)$ ]]; then
        le_num="${BASH_REMATCH[1]}"
        le_desc=""
    else
        # No LE pattern - use cleaned title as description
        le_num=""
        le_desc="$clean_title"
    fi

    # Output: "num|desc"
    echo "${le_num}|${le_desc}"
}

# ─────────────────────────────────────────────
# Cookie validation
# ─────────────────────────────────────────────
check_cookies() {
    local domain="$1"

    verbose "Checking cookie file: $COOKIE_FILE"

    if [[ ! -f "$COOKIE_FILE" ]] || [[ ! -s "$COOKIE_FILE" ]]; then
        error "No valid cookie file found!"
        error "Please export cookies using 'Get cookies.txt LOCALLY' browser extension"
        exit 1
    fi

    if ! grep -qi "MoodleSession" "$COOKIE_FILE"; then
        error "No MoodleSession cookie found in cookies.txt!"
        error "Please re-export cookies after logging into Moodle"
        exit 1
    fi

    verbose "Found existing cookies:"
    grep -v "^#" "$COOKIE_FILE" | head -5 || true

    log "Testing session validity..."

    local moodle_url="https://${domain}/moodle/my/"
    local moodle_code
    moodle_code=$(http_code "$moodle_url")

    if [[ "$moodle_code" != "200" ]]; then
        error "Session test returned HTTP $moodle_code"
        exit 1
    fi

    local test_content
    test_content=$(fetch "$moodle_url")
    if echo "$test_content" | grep -qi "login.*password\|you are not logged in"; then
        error "Session expired (got login page)"
        exit 1
    fi

    log "Session is valid"
    return 0
}

# ─────────────────────────────────────────────
# Extract and download files from HTML
# ─────────────────────────────────────────────
extract_and_download_files() {
    local html="$1"
    local domain="$2"
    local dest_dir="$3"

    verbose "Extracting files from HTML ($(echo "$html" | wc -c) bytes)"

    # Find PDF links
    local pdf_links
    pdf_links=$(echo "$html" | \
        grep -oi 'href="[^"]*\.pdf[^"]*"' | \
        sed 's/href="//i; s/"$//' | \
        sed 's/&amp;/\&/g' || true)

    # Find pluginfile links
    local plugin_links
    plugin_links=$(echo "$html" | \
        grep -o 'href="[^"]*pluginfile\.php[^"]*"' | \
        sed 's/href="//; s/"$//' | \
        sed 's/&amp;/\&/g' || true)

    local all_links
    all_links=$(printf "%s\n%s" "$pdf_links" "$plugin_links" | sort -u | grep -v '^$' || true)

    while IFS= read -r file_url; do
        [[ -z "$file_url" ]] && continue

        if [[ "$file_url" != http* ]]; then
            file_url="https://${domain}${file_url}"
        fi

        local filename
        filename=$(get_filename_from_headers "$file_url")

        # Check if already exists
        local sanitized_name
        sanitized_name=$(sanitize_filename "$filename")
        if [[ -f "${dest_dir}/${sanitized_name}" || -f "${dest_dir}/${sanitized_name}.pdf" ]]; then
            verbose "Skipped (exists): $sanitized_name"
            continue
        fi

        local content_type
        content_type=$(get_content_type "$file_url")

        if [[ "$content_type" == "application/pdf" ]]; then
            download_pdf "$file_url" "$dest_dir" "$filename"
        elif [[ "$content_type" == "application/zip"* || "$content_type" == "application/x-zip"* ]]; then
            download_zip "$file_url" "$dest_dir" "$filename"
        else
            verbose "Skipping file ($content_type): $filename"
        fi

    done <<< "$all_links"
}

# ─────────────────────────────────────────────
# SCRAPER MODE (unchanged)
# ─────────────────────────────────────────────
scrape_mode() {
    local domain="$1"
    local module="$2"
    local start_lek="${3:-1}"
    local end_lek="${4:-10}"

    local base_url="https://${domain}/extern/Module/${module}"
    mkdir -p "${OUTPUT_DIR}/${module}"

    log "Scraping module: $module (Lektion $start_lek to $end_lek)"

    for lek in $(seq "$start_lek" "$end_lek"); do
        log "═══ Lektion ${lek} ═══"
        local lec_dir="${base_url}/Lektion_${lek}"
        local consecutive_fails=0

        for le in {1..99}; do
            local patterns=(
                "${module}_Lektion${lek}_LE${le}.pdf"
                "${module}_Lektion${lek}_LE$(printf '%02d' $le).pdf"
                "${module}_Lektion$(printf '%02d' $lek)_LE${le}.pdf"
            )

            local found=false
            for file in "${patterns[@]}"; do
                local url="${lec_dir}/${file}"
                local code
                code=$(http_code "$url")

                if [[ "$code" == "200" ]]; then
                    log "  Downloading: $file"
                    download_pdf "$url" "${OUTPUT_DIR}/${module}"
                    consecutive_fails=0
                    found=true
                    break
                fi
            done

            if [[ "$found" == false ]]; then
                consecutive_fails=$((consecutive_fails + 1))
                if (( consecutive_fails >= 3 )); then
                    break
                fi
            fi
        done
    done
}

# ─────────────────────────────────────────────
# SPIDER MODE
# ─────────────────────────────────────────────
spider_mode() {
    local domain="$1"
    local course_id="$2"

    local base_url="https://${domain}/moodle"
    local course_url="${base_url}/course/view.php?id=${course_id}"
    local out_dir="${OUTPUT_DIR}/course_${course_id}"

    mkdir -p "$out_dir"

    log "Spidering course: $course_id"
    verbose "Course URL: $course_url"
    verbose "Output: $out_dir"

    # Track processed URLs
    declare -A processed_urls

    # Track LEK folders: lek_folders[1]="/path/to/LEK1_..."
    declare -A lek_folders

    # Module code (will be detected from first PDF/ZIP)
    local module_code=""

    # ─────────────────────────────────────────
    # Fetch course overview
    # ─────────────────────────────────────────
    log "Fetching main course page..."
    local course_html
    course_html=$(fetch "$course_url")

    if echo "$course_html" | grep -qi "login.*password\|you are not logged in"; then
        error "Got login page - session invalid!"
        exit 1
    fi

    local course_title
    course_title=$(extract_title "$course_html")
    log "Course title: $course_title"

    # ─────────────────────────────────────────
    # Find mod/url links first (to get module code from Modul_Ordner)
    # ─────────────────────────────────────────
    log "Looking for URL resources (Modul-Ordner)..."

    local url_links
    url_links=$(echo "$course_html" | \
        grep -o 'href="[^"]*/mod/url/view\.php?id=[0-9]*[^"]*"' | \
        sed 's/href="//; s/"$//' | \
        sed 's/&amp;/\&/g' | \
        sort -u || true)

    while IFS= read -r url_path; do
        [[ -z "$url_path" ]] && continue

        local url_full
        if [[ "$url_path" == http* ]]; then
            url_full="$url_path"
        else
            url_full="${base_url}/${url_path#/}"
        fi

        [[ -n "${processed_urls[$url_full]:-}" ]] && continue
        processed_urls[$url_full]=1

        log "  Processing URL resource: $url_full"

        # Follow redirect
        local final_url
        final_url=$(get_final_url "$url_full")
        verbose "    Final URL: $final_url"

        if [[ "$final_url" != "$url_full" ]]; then
            processed_urls[$final_url]=1

            local url_content_type
            url_content_type=$(get_content_type "$final_url")
            verbose "    Content-Type: $url_content_type"

            local filename
            filename=$(get_filename_from_headers "$final_url")

            # Extract module code from filename
            if [[ -z "$module_code" ]]; then
                module_code=$(extract_module_code "$filename")
                if [[ -n "$module_code" ]]; then
                    log "Detected module code: $module_code"
                fi
            fi

            # Default filename for Modul-Ordner
            if [[ -z "$filename" || "$filename" == "view.php"* ]]; then
                filename="${module_code:-Module}_Modul_Ordner.zip"
            fi

            if [[ "$url_content_type" == "application/pdf" ]]; then
                download_pdf "$final_url" "$out_dir" "$filename"
            elif [[ "$url_content_type" == "application/zip"* || "$url_content_type" == "application/x-zip"* || "$url_content_type" == "application/octet-stream"* ]]; then
                download_zip "$final_url" "$out_dir" "$filename"
            else
                verbose "    Skipping URL with type: $url_content_type"
            fi
        fi
    done <<< "$url_links"

    # ─────────────────────────────────────────
    # Convert course overview to PDF
    # ─────────────────────────────────────────
    log "Converting course overview to PDF..."
    html_to_pdf "$course_url" "$out_dir" "${module_code:-Kurs}_Kursübersicht" "$domain"

    # ─────────────────────────────────────────
    # Find section links (LEK pages)
    # ─────────────────────────────────────────
    log "Looking for course sections..."

    local section_links
    section_links=$(echo "$course_html" | \
        grep -o 'href="[^"]*course/view\.php?id='"${course_id}"'[^"]*section=[0-9]*[^"]*"' | \
        sed 's/href="//; s/"$//' | \
        sed 's/&amp;/\&/g' | \
        sort -t'=' -k3 -n -u || true)

    local section_count
    section_count=$(echo "$section_links" | grep -c . || echo "0")
    log "Found $section_count course sections"

    # ─────────────────────────────────────────
    # Process each section (LEK)
    # ─────────────────────────────────────────
    while IFS= read -r section_path; do
        [[ -z "$section_path" ]] && continue

        local section_url
        if [[ "$section_path" == http* ]]; then
            section_url="$section_path"
        else
            section_url="${base_url}/${section_path#/}"
        fi

        [[ -n "${processed_urls[$section_url]:-}" ]] && continue
        processed_urls[$section_url]=1

        # Parse section number from URL
        local section_num
        section_num=$(parse_section_number "$section_url")

        if [[ -z "$section_num" ]]; then
            verbose "Skipping URL without section number: $section_url"
            continue
        fi

        log "═══ Processing Section $section_num ═══"
        verbose "  URL: $section_url"

        # Fetch section page
        local section_html
        section_html=$(fetch "$section_url")

        # Extract section name (e.g., "LEKTION 2 | PowerShell")
        local raw_section_name
        raw_section_name=$(extract_section_name "$section_html")
        verbose "  Raw section name: $raw_section_name"

        # Parse section title to get LEK number and actual title
        local parsed_title
        parsed_title=$(parse_section_title "$raw_section_name" "$section_num")

        local lek_num
        local lek_title
        lek_num=$(echo "$parsed_title" | cut -d'|' -f1)
        lek_title=$(echo "$parsed_title" | cut -d'|' -f2-)

        verbose "  Parsed LEK: $lek_num | Title: $lek_title"

        # Create LEK folder name
        local lek_folder_name="LEK${lek_num}"
        if [[ -n "$lek_title" ]]; then
            local clean_title
            clean_title=$(sanitize_filename "$lek_title")
            # Truncate if too long
            if [[ ${#clean_title} -gt 60 ]]; then
                clean_title="${clean_title:0:60}"
            fi
            lek_folder_name="LEK${lek_num}_${clean_title}"
        fi

        local lek_folder="${out_dir}/${lek_folder_name}"
        mkdir -p "$lek_folder"
        lek_folders[$lek_num]="$lek_folder"

        log "  Folder: $lek_folder_name"

        # Convert section page to PDF (LEK overview)
        html_to_pdf "$section_url" "$lek_folder" "${module_code:-LEK${lek_num}}_LEK${lek_num}_Übersicht" "$domain"

        # Extract PDF files from section page
        extract_and_download_files "$section_html" "$domain" "$lek_folder"

        # ─────────────────────────────────────
        # Find nested pages within this section (LE pages)
        # ─────────────────────────────────────
        local nested_links
        nested_links=$(echo "$section_html" | \
            grep -o 'href="[^"]*/mod/\(page\|resource\|url\)/view\.php?id=[0-9]*[^"]*"' | \
            sed 's/href="//; s/"$//' | \
            sed 's/&amp;/\&/g' | \
            sort -u || true)

        while IFS= read -r nested_path; do
            [[ -z "$nested_path" ]] && continue

            local nested_url
            if [[ "$nested_path" == http* ]]; then
                nested_url="$nested_path"
            else
                nested_url="${base_url}/${nested_path#/}"
            fi

            [[ -n "${processed_urls[$nested_url]:-}" ]] && continue
            processed_urls[$nested_url]=1

            verbose "    Processing: $nested_url"

            # ─────────────────────────────────
            # Handle mod/url (redirects)
            # ─────────────────────────────────
            if [[ "$nested_url" == *"/mod/url/"* ]]; then
                local final_url
                final_url=$(get_final_url "$nested_url")

                if [[ "$final_url" != "$nested_url" && -z "${processed_urls[$final_url]:-}" ]]; then
                    processed_urls[$final_url]=1

                    local url_ct
                    url_ct=$(get_content_type "$final_url")

                    if [[ "$url_ct" == "application/pdf" ]]; then
                        download_pdf "$final_url" "$lek_folder"
                    elif [[ "$url_ct" == "application/zip"* ]]; then
                        download_zip "$final_url" "$lek_folder"
                    fi
                fi
                continue
            fi

            # ─────────────────────────────────
            # Check content type BEFORE fetching
            # ─────────────────────────────────
            local nested_ct
            nested_ct=$(get_content_type "$nested_url")
            verbose "      Content-Type: $nested_ct"

            if [[ "$nested_ct" == "application/pdf" ]]; then
                log "      Direct PDF resource"
                download_pdf "$nested_url" "$lek_folder"
                continue
            elif [[ "$nested_ct" == "application/zip"* ]]; then
                log "      Direct ZIP resource"
                download_zip "$nested_url" "$lek_folder"
                continue
            elif [[ "$nested_ct" != "text/html"* ]]; then
                verbose "      Skipping non-HTML: $nested_ct"
                continue
            fi

            # ─────────────────────────────────
            # It's HTML - fetch and process
            # ─────────────────────────────────
            local nested_html
            nested_html=$(fetch "$nested_url")

            # Extract LE title (e.g., "SYS2K: LE 1 - Description")
            local raw_le_title
            raw_le_title=$(extract_le_title "$nested_html")
            verbose "      Raw LE Title: $raw_le_title"

            # Extract and download embedded files first
            extract_and_download_files "$nested_html" "$domain" "$lek_folder"

            # Parse LE title to get number and description
            local parsed_le
            parsed_le=$(parse_le_title "$raw_le_title" "$module_code")

            local le_num
            local le_desc
            le_num=$(echo "$parsed_le" | cut -d'|' -f1)
            le_desc=$(echo "$parsed_le" | cut -d'|' -f2-)

            verbose "      Parsed LE: $le_num | Desc: $le_desc"

            # Build clean PDF filename
            local le_filename=""
            if [[ -n "$le_num" ]]; then
                # Have LE number: MODULE_LEKN_LEN_Description.pdf
                le_filename="${module_code:-LE}_LEK${lek_num}_LE${le_num}"
                if [[ -n "$le_desc" ]]; then
                    local clean_desc
                    clean_desc=$(sanitize_filename "$le_desc")
                    if [[ ${#clean_desc} -gt 50 ]]; then
                        clean_desc="${clean_desc:0:50}"
                    fi
                    le_filename="${le_filename}_${clean_desc}"
                fi
            else
                # No LE number: MODULE_LEKN_Description.pdf
                le_filename="${module_code:-LE}_LEK${lek_num}"
                if [[ -n "$le_desc" && "$le_desc" != "Kurs"* ]]; then
                    local clean_desc
                    clean_desc=$(sanitize_filename "$le_desc")
                    if [[ ${#clean_desc} -gt 50 ]]; then
                        clean_desc="${clean_desc:0:50}"
                    fi
                    le_filename="${le_filename}_${clean_desc}"
                fi
            fi

            # Only convert if we have a meaningful filename
            if [[ -n "$le_filename" ]]; then
                html_to_pdf "$nested_url" "$lek_folder" "$le_filename" "$domain"
            fi

        done <<< "$nested_links"

    done <<< "$section_links"

    # ─────────────────────────────────────────
    # Final scan of main page for any missed files
    # ─────────────────────────────────────────
    log "Final scan for additional files..."
    extract_and_download_files "$course_html" "$domain" "$out_dir"

    # ─────────────────────────────────────────
    # Summary
    # ─────────────────────────────────────────
    echo ""
    log "═══ Summary ═══"
    log "Module code: ${module_code:-unknown}"
    log "Course folder: $out_dir"
    log "LEK folders created: ${#lek_folders[@]}"
    for lek_num in $(echo "${!lek_folders[@]}" | tr ' ' '\n' | sort -n); do
        local folder="${lek_folders[$lek_num]}"
        local folder_name
        folder_name=$(basename "$folder")
        local file_count
        file_count=$(find "$folder" -type f 2>/dev/null | wc -l)
        log "  $folder_name: $file_count files"
    done

    local root_files
    root_files=$(find "$out_dir" -maxdepth 1 -type f 2>/dev/null | wc -l)
    log "  Root folder: $root_files files"
}

# ─────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────
main() {
    local mode="${1:-}"

    echo "═══════════════════════════════════════════════════"
    echo " Moodle PDF Downloader v3.4.0"
    echo "═══════════════════════════════════════════════════"
    echo ""

    check_dependencies

    case "$mode" in
        scrape)
            local domain="${2:?Domain required}"
            check_cookies "$domain"
            scrape_mode "$domain" "${3:?Module required}" "${4:-1}" "${5:-10}"
            ;;
        spider)
            local domain="${2:?Domain required}"
            check_cookies "$domain"
            spider_mode "$domain" "${3:?Course ID required}"
            ;;
        *)
            echo "Usage:"
            echo "  $0 scrape <domain> <module> [start] [end]"
            echo "  $0 spider <domain> <course_id>"
            echo ""
            echo "Prerequisites:"
            echo "  1. Log into Moodle in your browser"
            echo "  2. Export cookies with 'Get cookies.txt LOCALLY'"
            echo "  3. Save as cookies.txt in script directory"
            echo "  4. Install wkhtmltopdf: sudo apt install wkhtmltopdf"
            exit 1
            ;;
    esac

    echo ""
    log "Done! Files saved to: ${OUTPUT_DIR}/"
}

main "$@"
