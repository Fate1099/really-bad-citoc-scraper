This thing doesnt work right, dont use it.

# really-bad-citoc-scraper
Downloads your ciToc PDFs. Written by vibes. Tested by hope. Maintained by denial.
This can really only be used for ciToc. If you do not know what that is, you are in the wrong place.

# Really Bad CITOC Scraper

> A Moodle course material downloader that's held together with regex and prayer.

[![Vibe Coded](https://img.shields.io/badge/coded%20by-vibes-ff69b4)](https://en.wikipedia.org/wiki/Rubber_duck_debugging)
[![Works On My Machine](https://img.shields.io/badge/works-on%20my%20machine-green)](https://blog.codinghorror.com/the-works-on-my-machine-certification-program/)
[![No Tests](https://img.shields.io/badge/tests-none-red)](https://www.youtube.com/watch?v=dQw4w9WgXcQ)

## ⚠️ IMPORTANT DISCLAIMER

**This script was "vibe coded"** - written through iterative AI prompting without proper testing, code review, or security audits. It exists because someone needed to download 200+ PDFs and was too lazy to click each link manually.

### Why You Shouldn't Trust This Script

- 🍪 "Handles" your authentication cookies (sensitive data)
- 🐚 Uses `eval` to execute constructed shell commands
- 🤖 Written by an AI that cannot actually run or test code
- 🙏 Regex patterns based on observed HTML, not specifications
- 🔥 Will break when Moodle updates their HTML structure
- 🎰 Error handling philosophy: "log and hope for the best"

**Use at your own risk. Verify your downloads. Don't blame us.**

---

## What It Does

Downloads course materials from ciToc (moodle) platform:

- **Spider Mode**: Crawls course pages, follows links, downloads PDFs and ZIPs
- **Scrape Mode**: Guesses URL patterns for predictably-structured file servers

---

## Requirements

### System Dependencies

Debian/Ubuntu
```bash
sudo apt install curl wkhtmltopdf
```

Arch Linux
```bash
sudo pacman -S curl wkhtmltopdf
```

macOS (Homebrew)
```bash
brew install curl wkhtmltopdf
```

### Bash Version

Requires Bash 4.0+ (for associative arrays). Check with:
```bash
bash --version
```

### Browser Extension
You need a cookie export extension:
- **Firefox**: Get cookies.txt LOCALLY
- **Chrome**: Get cookies.txt LOCALLY

---
# Getting rbcs

## Clone the repository
```bash
git clone https://github.com/yourusername/really-bad-citoc-scraper.git
cd really-bad-citoc-scraper
```

## Make executable
```bash
chmod +x rbcs.sh
```

## QoL
Copy the script into ~/bin in your home folder for ease of use, or dont.

---

# Usage
## Step 1: Export Cookies

- Log into your ciToc Account in your browser
- Navigate to any course page
- Use the cookie extension to export cookies
- Save as cookies.txt in the script directory

(Human: Be careful about malicious Cookies.txt AddOns for both firefox and chrome! Only download trusted AddOns!)

## Step 2: Run the Script
### Spider Mode (Recommended)
```bash
./moodle.sh spider [domain] [course_id]

# Example
./moodle.sh spider learning.example.com 2408604
```

The course_id is in your course URL:

```bash
https://learning.example.com/moodle/course/view.php?id=2408604
                                                      ^^^^^^^^
```
### Scrape Mode

For direct file server access:
```bash
./moodle.sh scrape [domain] [module_code] [start_lek] [end_lek]

# Example: Download Lektions 1-5 of module SYS2K
./moodle.sh scrape learning.example.com SYS2K 1 5
```

---

# Troubleshooting
## "No MoodleSession cookie found"

Your cookie export doesn't include the session. Make sure you:

- Are logged into Moodle
- Export cookies from a Moodle page (not the login page)
- The cookie file is in Netscape format

## "Session expired (got login page)"

Your session has expired. Re-export cookies after logging in again.

## "wkhtmltopdf failed"

Some pages may fail to convert. Common causes:

- JavaScript-heavy content
- Authentication issues with embedded resources
- Malformed HTML

The script will warn and continue.

## Missing Files

The spider follows links it finds in the HTML. If files are:

- Loaded dynamically via JavaScript
- Behind additional authentication
- Using non-standard Moodle modules

...they won't be downloaded. Check manually.

---

# Acknowledgments

- **Claude (Anthropic)** - For writing most of this code through iterative prompting
- **The Human** - For pressing enter repeatedly until it worked
- **wkhtmltopdf** - For doing the actual hard work
- **curl** - The real MVP
