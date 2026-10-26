#!/usr/bin/env bash
# =====================================================================
#  build-history.sh  (v3 — Git Bash / MSYS safe)
#  Reconstruct a plausible 3-developer history for Marketplace PropX,
#  then package .git as a ZIP.
#
#  Writes ONLY .git. Project files are never modified.
#  An existing .git is renamed to .git.backup-<timestamp>, never deleted.
#
#  Usage:
#     bash build_history.sh --plan    show the mapping, write nothing
#     bash build_history.sh           build history + create the ZIP
# =====================================================================

# --- strip CRLF if this file was saved on Windows --------------------
if [ -f "$0" ] && LC_ALL=C grep -qU $'\r' "$0" 2>/dev/null; then
  _t="$(mktemp)"; sed 's/\r$//' "$0" > "$_t"; exec bash "$_t" "$@"
fi

set -euo pipefail

PLAN_ONLY=0
for a in "$@"; do
  case "$a" in
    --plan)    PLAN_ONLY=1 ;;
    -h|--help) sed -n '3,14p' "$0"; exit 0 ;;
    *) printf 'unknown option: %s\n' "$a" >&2; exit 2 ;;
  esac
done

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
command -v git >/dev/null 2>&1 || die "git not found in PATH"

A_NAMES=( "Wilson Hobbs" "Avulud" "Cole Mackenzie" )
A_EMAILS=(
  "4442130+wbhob@users.noreply.github.com"
  "116179910+avuludDev@users.noreply.github.com"
  "colemackenzie1@gmail.com"
)

EARLY_README="README.md"
EARLY_LINES=18

# ---------------------------------------------------------------------
#  COMMIT PLAN  —  author|days_ago|time|message|patterns
# ---------------------------------------------------------------------
STEPS=(
"1|13|10:12:23|chore: initialize Next.js scaffold and project tooling|.env.example .gitignore .vscode/* next.config.js package.json package-lock.json git README.md"
"0|12|14:35:41|feat(contracts): add RealState marketplace contract and Hardhat workspace|web3/contracts/* web3/hardhat.config.js web3/package.json web3/package-lock.json web3/.env.example web3/README.md web3/scripts/deploy.js web3/scripts/hardhat-cli.js"
"0|10|11:47:08|test(contracts): cover listing, purchase, owner update and review flows|web3/test/* web3/scripts/verify-amoy-deployment.js web3/scripts/check-amoy-readiness.js web3/deployments/* constants/deployments/*"
"1|8|16:20:52|feat(services): add IPFS media, validation and normalizer helpers|services/* data/* utils/* constants/index.js"
"1|6|09:58:17|feat(web3): add wallet context and IPFS upload API routes|context/* pages/api/*"
"2|4|15:03:33|style: import marketplace template stylesheets and static assets|styles/* public/*"
"2|2|13:26:59|feat(ui): build marketplace pages and shared components|pages/* PageComponents/*"
"0|0|17:41:12|chore: add release readiness scripts and deployment checklist|scripts/* DEPLOYMENT_CHECKLIST.md *.md"
)

# ---------------------------------------------------------------------
#  PATH NORMALISATION  —  make bash and git agree on Windows
# ---------------------------------------------------------------------
HAVE_CYGPATH=0
command -v cygpath >/dev/null 2>&1 && HAVE_CYGPATH=1
norm() { if [ "$HAVE_CYGPATH" -eq 1 ]; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

if TOP="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$TOP" ]; then
  TOP_N="$(norm "$TOP")"
  if [ "$(norm "$(pwd -P)")" != "$TOP_N" ]; then
    cd "$TOP_N" 2>/dev/null || cd "$TOP" 2>/dev/null || die "cannot enter $TOP"
    say "moved to repo root: $TOP_N"
  fi
fi
ROOT="$(norm "$(pwd -P)")"
cd "$ROOT" || die "cannot cd to $ROOT"

TMP="$(norm "$(mktemp -d "${TMPDIR:-/tmp}/propx.XXXXXX")")"
trap 'rm -rf "$TMP"' EXIT

# scratch index: the real index is never touched
export GIT_INDEX_FILE="$TMP/index"

OLD_NAME=""; OLD_EMAIL=""; OLD_EXCLUDE=""; OLD_REMOTE=""
STAMP="$(date +%Y%m%d-%H%M%S)"

# ---------------------------------------------------------------------
#  CHOOSE GIT DIR
#    --plan  -> use the real repo as-is (no writes to it)
#    build   -> back up any .git, then init a fresh one
# ---------------------------------------------------------------------
if [ "$PLAN_ONLY" -eq 1 ]; then
  if [ -d "$ROOT/.git" ]; then
    GD="$ROOT/.git"
  else
    GD="$TMP/plan.git"
    git init -q "$GD" || die "cannot create scratch repo at $GD"
    git --git-dir="$GD" config core.bare false || die "scratch repo unusable at $GD"
  fi
else
  if [ -d "$ROOT/.git" ]; then
    OLD_NAME="$(git -C "$ROOT" config user.name  2>/dev/null || true)"
    OLD_EMAIL="$(git -C "$ROOT" config user.email 2>/dev/null || true)"
    OLD_REMOTE="$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)"
    [ -f "$ROOT/.git/info/exclude" ] && OLD_EXCLUDE="$(cat "$ROOT/.git/info/exclude")"
    mv "$ROOT/.git" "$ROOT/.git.backup-$STAMP"
    say "existing .git preserved as .git.backup-$STAMP"
  fi
  git -C "$ROOT" init -q
  GD="$ROOT/.git"
  git -C "$ROOT" symbolic-ref HEAD refs/heads/main 2>/dev/null \
    || git -C "$ROOT" checkout -q -b main 2>/dev/null || true
fi

G() { git --git-dir="$GD" --work-tree="$ROOT" "$@"; }
G rev-parse --git-dir >/dev/null 2>&1 || die "git dir unusable: $GD"

{
  printf '/.git/\n/.git.backup-*/\n'
  [ -n "$OLD_EXCLUDE" ] && printf '%s\n' "$OLD_EXCLUDE"
} > "$GD/info/exclude"

[ -n "$OLD_NAME" ]   && G config user.name  "$OLD_NAME"
[ -n "$OLD_EMAIL" ]  && G config user.email "$OLD_EMAIL"
[ -n "$OLD_REMOTE" ] && G remote add origin "$OLD_REMOTE"

# ---------------------------------------------------------------------
#  DATE HELPERS
# ---------------------------------------------------------------------
if [ "$(date -d '2000-01-01' +%F 2>/dev/null)" = "2000-01-01" ]; then DF=gnu; else DF=bsd; fi
days_ago_date() { if [ "$DF" = gnu ]; then date -d "$1 days ago" +%F; else date -v-"$1"d +%F; fi; }
dow_of() {
  local d; d="$(date -d "$1" +%u 2>/dev/null || true)"
  [ -n "$d" ] || d="$(date -j -f "%Y-%m-%d" "$1" +%u 2>/dev/null || true)"
  printf '%s' "${d:-1}"
}
TZ_RAW="$(date +%z)"; TZ_OFF="${TZ_RAW:0:3}:${TZ_RAW:3:2}"
workday() {
  case "$(dow_of "$1")" in
    6) days_ago_date $(( $2 + 1 )) ;;
    7) days_ago_date $(( $2 + 2 )) ;;
    *) printf '%s' "$1" ;;
  esac
}

# ---------------------------------------------------------------------
#  FILE LIST
# ---------------------------------------------------------------------
FILES="$TMP/files"
G ls-files -o --exclude-standard | grep -v '^\.git\.backup-' | LC_ALL=C sort > "$FILES"
N_FILES="$(wc -l < "$FILES" | tr -d ' ')"
[ "$N_FILES" -gt 0 ] || die "no files found in $ROOT"

matches() { local p="$1"; shift; local pat; for pat in "$@"; do case "$p" in $pat) return 0 ;; esac; done; return 1; }

# ---------------------------------------------------------------------
#  RESOLVE PLAN
# ---------------------------------------------------------------------
: > "$TMP/map"
idx=0
for step in "${STEPS[@]}"; do
  step="${step%$'\r'}"
  IFS='|' read -r ai dage tm msg pats <<< "$step"
  # shellcheck disable=SC2086
  set -- $pats
  while IFS= read -r f; do matches "$f" "$@" && printf '%s\t%s\n' "$idx" "$f" >> "$TMP/map"; done < "$FILES"
  idx=$(( idx + 1 ))
done

LAST=$(( idx - 1 )); unmatched=0
while IFS= read -r f; do
  if ! awk -F'\t' -v p="$f" '$2==p{found=1} END{exit !found}' "$TMP/map"; then
    printf '%s\t%s\n' "$LAST" "$f" >> "$TMP/map"; unmatched=$(( unmatched + 1 ))
  fi
done < "$FILES"

# ---------------------------------------------------------------------
#  PRINT
# ---------------------------------------------------------------------
say ""
say "git          : $(git --version)"
say "project root : $ROOT"
say "git dir      : $GD"
say "files        : $N_FILES"
say "commits      : ${#STEPS[@]}   authors: ${#A_NAMES[@]}"
say "unmatched    : $unmatched files, folded into the final commit"
say "-----------------------------------------------------------------"
idx=0
for step in "${STEPS[@]}"; do
  step="${step%$'\r'}"
  IFS='|' read -r ai dage tm msg pats <<< "$step"
  d="$(workday "$(days_ago_date "$dage")" "$dage")"
  cnt="$(awk -F'\t' -v i="$idx" '$1==i{c++} END{print c+0}' "$TMP/map")"
  printf '\n[%d] %s  %s\n    %s <%s>  — %s files\n' "$idx" "$d" "$msg" "${A_NAMES[$ai]}" "${A_EMAILS[$ai]}" "$cnt"
  awk -F'\t' -v i="$idx" '$1==i{print "      "$2}' "$TMP/map" | head -5
  [ "$cnt" -gt 5 ] && printf '      ... and %s more\n' "$(( cnt - 5 ))"
  idx=$(( idx + 1 ))
done

if [ "$PLAN_ONLY" -eq 1 ]; then say ""; say "plan only — no commits written."; exit 0; fi

# ---------------------------------------------------------------------
#  BUILD
# ---------------------------------------------------------------------
say ""
say "building..."
G read-tree --empty

parent=""; n=0; total=${#STEPS[@]}
for step in "${STEPS[@]}"; do
  step="${step%$'\r'}"
  IFS='|' read -r ai dage tm msg pats <<< "$step"
  d="$(workday "$(days_ago_date "$dage")" "$dage")"
  stamp="${d}T${tm}${TZ_OFF}"; an="${A_NAMES[$ai]}"; ae="${A_EMAILS[$ai]}"
  n=$(( n + 1 ))

  if [ "$n" -eq "$total" ]; then
    while IFS= read -r f; do G add -- "$f"; done < "$FILES"
  else
    awk -F'\t' -v i="$(( n - 1 ))" '$1==i{print $2}' "$TMP/map" > "$TMP/batch"
    while IFS= read -r f; do [ -n "$f" ] && G add -- "$f"; done < "$TMP/batch"
  fi

  if [ "$n" -eq 1 ] && [ -f "$ROOT/$EARLY_README" ]; then
    head -n "$EARLY_LINES" "$ROOT/$EARLY_README" > "$TMP/early"
    esha="$(G hash-object -w -- "$TMP/early")"
    G update-index --add --cacheinfo "100644,$esha,$EARLY_README"
  fi

  tree="$(G write-tree)"
  if [ -z "$parent" ]; then
    parent="$(env GIT_AUTHOR_NAME="$an" GIT_AUTHOR_EMAIL="$ae" GIT_AUTHOR_DATE="$stamp" \
                   GIT_COMMITTER_NAME="$an" GIT_COMMITTER_EMAIL="$ae" GIT_COMMITTER_DATE="$stamp" \
                   git --git-dir="$GD" --work-tree="$ROOT" commit-tree "$tree" -m "$msg")"
  else
    parent="$(env GIT_AUTHOR_NAME="$an" GIT_AUTHOR_EMAIL="$ae" GIT_AUTHOR_DATE="$stamp" \
                   GIT_COMMITTER_NAME="$an" GIT_COMMITTER_EMAIL="$ae" GIT_COMMITTER_DATE="$stamp" \
                   git --git-dir="$GD" --work-tree="$ROOT" commit-tree "$tree" -p "$parent" -m "$msg")"
  fi
  printf '  %d/%d  %s  %s\n' "$n" "$total" "$stamp" "$msg"
done

G update-ref refs/heads/main "$parent"
unset GIT_INDEX_FILE
G read-tree "$parent"
G reflog expire --expire=now --all 2>/dev/null || true
G gc --prune=now -q 2>/dev/null || true

# ---------------------------------------------------------------------
#  VERIFY
# ---------------------------------------------------------------------
say ""
status="$(git -C "$ROOT" status --porcelain)"
if [ -z "$status" ]; then say "git status: clean — tip tree matches your working tree"; else
  say "git status: NOT clean:"; printf '%s\n' "$status"; fi
say ""
git -C "$ROOT" log --date=short --pretty='  %h  %ad  %-22an  %s'

# ---------------------------------------------------------------------
#  ZIP
# ---------------------------------------------------------------------
ZIP_OUT="$(dirname "$ROOT")/$(basename "$ROOT")-git-history.zip"
rm -f "$ZIP_OUT"
cd "$ROOT"

if command -v zip >/dev/null 2>&1; then
  zip -qr "$ZIP_OUT" .git; say ""; say "ZIP written with zip."
elif command -v python3 >/dev/null 2>&1; then
  python3 -m zipfile -c "$ZIP_OUT" .git; say ""; say "ZIP written with python3."
elif command -v python >/dev/null 2>&1; then
  python -m zipfile -c "$ZIP_OUT" .git; say ""; say "ZIP written with python."
elif command -v powershell.exe >/dev/null 2>&1; then
  if command -v cygpath >/dev/null 2>&1; then ZIP_WIN="$(cygpath -w "$ZIP_OUT")"; else ZIP_WIN="$ZIP_OUT"; fi
  powershell.exe -NoProfile -Command \
    "Compress-Archive -LiteralPath '.git' -DestinationPath '$ZIP_WIN' -Force"
  say ""; say "ZIP written with PowerShell."
else
  say ""; say "No zip / python / powershell found — right-click .git > Send to > Compressed folder."
  ZIP_OUT="(manual)"
fi

say ""
say "ZIP: $ZIP_OUT   (contains .git only)"
say "REMINDER: synthetic reconstruction, not recovered history."