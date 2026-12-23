#!/usr/bin/env bash
# Creates a new Slidev deck from this skill's templates, scripts and kit.
#
#   ./new-deck.sh my-talk                      # creates ./my-talk and runs npm install
#   ./new-deck.sh                              # scaffolds into the current folder (same as "."); its name is the deck's name
#   ./new-deck.sh .                            # the same, explicitly
#   ./new-deck.sh my-talk --no-install         # copy only
#   ./new-deck.sh my-talk --host github-pages  # also add a hosting setup (references/hosting.md)
#
# Use "." from inside a talk's own folder: a deploy script that takes the slug from the folder
# name then sees the talk's name, not a subfolder's. In place, the stubs of a shared template/
# setup (presentation.md, index.html, images/avatar.png, CLAUDE.md, themes and layouts
# symlinks) are left alone; anything else already in the folder makes the script stop.
set -euo pipefail

origin=$(pwd -P)
skill_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Each folder in templates/hosting/ is a --host option, unless it has a .not-ready marker
# (a template that still has to pass its tests on a real repo; references/hosting.md says how
# to copy it by hand meanwhile)
hosts=""
for dir in "$skill_dir"/templates/hosting/*/; do
  dir=${dir%/}
  [[ -e $dir/.not-ready ]] || hosts+="${dir##*/} "
done

usage() {
  local choices=${hosts% }
  echo "Usage: $0 [deck-dir] [--no-install] [--host ${choices// /|}]" >&2
  exit 1
}

# The deck folder is optional and defaults to the current one; a name given wins over that
deck=.
if [[ $# -ge 1 && $1 != -* ]]; then
  deck=$1
  shift
fi
install=true
host=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --no-install) install=false ;;
    --host)
      [[ $# -ge 2 ]] || usage
      host=$2
      shift
      ;;
    *) usage ;;
  esac
  shift
done

if [[ -n $host && " $hosts" != *" $host "* ]]; then
  echo "Unknown host '$host'. Pick one of: ${hosts% }" >&2
  exit 1
fi

# Stubs from the shared template/ setup, which may already sit in a talk folder
is_template_stub() {
  case $1 in
    presentation.md | index.html | CLAUDE.md | images | themes | layouts | .DS_Store) return 0 ;;
    *) return 1 ;;
  esac
}

if [[ -e $deck && ! -d $deck ]]; then
  echo "$deck exists and isn't a folder." >&2
  exit 1
fi
if [[ -d $deck ]]; then
  blockers=()
  shopt -s nullglob dotglob
  for entry in "$deck"/*; do
    name=${entry##*/}
    if [[ $name == images && ! -L $entry ]]; then
      # images/ is fine when it only holds the template's avatar
      for img in "$entry"/* "$entry"/.[!.]*; do
        [[ -e $img || -L $img ]] || continue
        [[ ${img##*/} == avatar.png ]] || blockers+=("images/${img##*/}")
      done
    elif ! is_template_stub "$name"; then
      blockers+=("$name")
    fi
  done
  shopt -u nullglob dotglob
  if (( ${#blockers[@]} > 0 )); then
    echo "$deck isn't empty; it holds ${blockers[*]} besides the template stubs. Pick a new folder, or clear those out." >&2
    exit 1
  fi
fi

mkdir -p "$deck"
cd "$deck"
in_place=false
[[ $deck == . || $(pwd -P) == "$origin" ]] && in_place=true

cp -r "$skill_dir/scripts" .
cp -r "$skill_dir/references/kit/components" "$skill_dir/references/kit/utils" "$skill_dir/references/kit/styles" .
cp "$skill_dir/templates/slides.md" "$skill_dir/templates/style.css" .
cp "$skill_dir/templates/gitignore" .gitignore
cp "$skill_dir/templates/env.example" .env.example
cp "$skill_dir/templates/nvmrc" .nvmrc
# The README's header is the deck's folder name; the agent replaces its pun placeholder
readme=$(<"$skill_dir/templates/README.md")
printf '%s\n' "${readme//__DECK_NAME__/$(basename "$(pwd)")}" > README.md

# Each deck gets its own dev port, so decks can run side by side and the agent
# configs below point at this deck's MCP server (http://localhost:<port>/__mcp)
port_in_use() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
port=$((3100 + RANDOM % 900))
while port_in_use "$port"; do port=$((3100 + RANDOM % 900)); done
sed "s/--port 3030/--port $port/" "$skill_dir/templates/package.json" > package.json
mcp_url="http://localhost:$port/__mcp"

# Claude Code, Cursor and Codex each read their own project-scoped MCP config
cat > .mcp.json <<EOF
{
  "mcpServers": {
    "slidev": { "type": "http", "url": "$mcp_url" }
  }
}
EOF
mkdir -p .cursor .codex
cat > .cursor/mcp.json <<EOF
{
  "mcpServers": {
    "slidev": { "url": "$mcp_url" }
  }
}
EOF
cat > .codex/config.toml <<EOF
[mcp_servers.slidev]
url = "$mcp_url"
EOF

# The closing GIF ships with the deck, since venue Wi-Fi is unreliable
mkdir -p public/images
if ! curl -sfL -o public/images/fin.gif https://media.giphy.com/media/11RgbBSgomKx6o/giphy.gif; then
  echo "Couldn't download the fin GIF; fetch it into public/images/fin.gif before the talk." >&2
fi

# Hosting is opt-in: copy the chosen template's files (workflows, deploy scripts) into the deck
if [[ -n $host ]]; then
  cp -R "$skill_dir/templates/hosting/$host/." .
fi

echo "Created $(pwd) (dev server and MCP on port $port)"

node_major() { node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0; }
switched=""

if $install; then
  # an older default Node: switch to the deck's .nvmrc with fnm or nvm, when either is installed
  if (( $(node_major) < 24 )); then
    if command -v fnm >/dev/null; then
      eval "$(fnm env)"
      fnm use --install-if-missing >/dev/null && switched="fnm use"
    elif [[ -s ${NVM_DIR:-$HOME/.nvm}/nvm.sh ]]; then
      set +u
      source "${NVM_DIR:-$HOME/.nvm}/nvm.sh"
      nvm install >/dev/null && switched="nvm use"
      set -u
    fi
  fi
  if (( $(node_major) < 24 )); then
    echo "Slidev here needs Node 24 or newer (found $(node_major)). Switch with your version manager in $(pwd), then run 'npm install && npx playwright install chromium'." >&2
    exit 1
  fi
  npm install
  # newer npm skips playwright-chromium's install script, which downloads the browser
  # the notes PDF renders with, so fetch it explicitly (a no-op when it's cached)
  npx --no-install playwright install chromium
fi

if [[ -n $switched ]]; then
  echo "Your shell's default Node is older than 24; this script switched with '$switched'. Run '$switched' in $(pwd) before npm commands."
fi
case $host in
  github-pages)
    echo "Hosting: .github/workflows/pages.yml publishes the deck on every push to main."
    echo "  Before the first push: Settings -> Pages -> Source: GitHub Actions, and commit package-lock.json."
    echo "  The static build includes your speaker notes; see references/hosting.md in the skill."
    ;;
  s3-cloudfront)
    echo "Hosting: scripts/deploy-s3.sh builds the deck and syncs it to S3 under /<deck>/, then invalidates CloudFront."
    echo "  Set DECK_BUCKET and DECK_DISTRIBUTION_ID (and AWS credentials) first. The bucket and distribution are yours to set up."
    echo "  The static build includes your speaker notes; see references/hosting.md in the skill."
    ;;
esac
if $in_place; then
  echo "Next: ${switched:+$switched && }npm run dev"
  echo "Then start your agent in $(pwd), so it connects to the deck's slidev MCP server."
else
  echo "Next: cd $deck && ${switched:+$switched && }npm run dev"
  echo "Then start your agent in $deck, so it connects to the deck's slidev MCP server."
fi
