#!/usr/bin/env bash
set -euo pipefail

# checklist - multi-list terminal checklist with TTL and TUI (whiptail fallback)
# - Uses DATA_DIR/${list}.txt with lines: STATUS|CREATED_EPOCH|TTL_SECONDS|TEXT
# - STATUS: 0 (not done), 1 (done)
# - TTL format examples accepted: 30s 10m 4h 3d 2w (or plain seconds)
#
# Interactive TUI: requires whiptail (commonly available). If not present, falls back
# to an interactive CLI menu.
#
# Example usage (CLI):
#   checklist lists
#   checklist create errands
#   checklist add errands "Buy milk" 3d
#   checklist list errands
#   checklist check errands 1
#   checklist edit errands 1 "Buy almond milk" 2d
#   checklist remove errands 1
#   checklist clear errands
#   checklist delete errands
#   checklist stats errands

DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/checklists"
mkdir -p "$DATA_DIR"

DATE_CMD=date   # change to gdate on macOS if you installed coreutils (gdate)
WHIPTAL_CMD=""
if command -v whiptail >/dev/null 2>&1; then
  WHIPTAL_CMD=whiptail
elif command -v dialog >/dev/null 2>&1; then
  # if dialog exists but not whiptail, use dialog (translate args where possible)
  WHIPTAL_CMD=dialog
fi

die(){ echo "Error: $*" >&2; exit 1; }

# TTL parsing: "3d", "10m", "30s", "2w", or plain integer seconds
parse_ttl(){
  local s="$1"
  [ -z "$s" ] && { echo 0; return; }
  if [[ "$s" =~ ^[0-9]+$ ]]; then echo "$s"; return; fi
  if [[ "$s" =~ ^([0-9]+)([smhdwSMHDW])$ ]]; then
    local n="${BASH_REMATCH[1]}"
    local u="${BASH_REMATCH[2],,}"
    case "$u" in
      s) echo $((n));;
      m) echo $((n * 60));;
      h) echo $((n * 3600));;
      d) echo $((n * 86400));;
      w) echo $((n * 86400 * 7));;
    esac
  else
    die "Invalid TTL: $s (use e.g. 30s 10m 4h 3d 2w)"
  fi
}

list_path(){ printf "%s/%s.txt" "$DATA_DIR" "$1"; }

ensure_list_exists(){
  local f; f="$(list_path "$1")"
  [ -f "$f" ] || die "List '$1' does not exist. Create with: checklist create $1"
}

# Render list: print indexed items with mark and (killed) indicator
render_list_to_stdout(){
  local list="$1"
  local file; file="$(list_path "$list")"
  local now; now=$("$DATE_CMD" +%s)
  if [ ! -s "$file" ]; then
    echo "(no items in '$list')"
    return
  fi
  awk -F'|' -v now="$now" '{
    idx=NR
    status=$1
    created=$2+0
    ttl=$3+0
    text=$4
    killed = (ttl>0 && (now - created) >= ttl && status==0)
    mark = (status=="1" ? "[x]" : "[ ]")
    extra=""
    if(killed) extra = " (killed)"
    if(ttl>0){
      rem = ttl - (now - created)
      if(rem<=0) remstr="expired"
      else {
        days=int(rem/86400)
        hrs=int((rem%86400)/3600)
        mins=int((rem%3600)/60)
        remstr=""
        if(days>0) remstr=remstr days "d"
        if(hrs>0) remstr=remstr hrs "h"
        if(mins>0) remstr=remstr mins "m"
      }
      printf "%2d. %s %s%s -- ttl:%s\n", idx, mark, text, extra, remstr
    } else {
      printf "%2d. %s %s%s\n", idx, mark, text, extra
    }
  }' "$file"
}

# Core operations
cmd_lists(){ echo "Available lists:"; ls -1 "$DATA_DIR" 2>/dev/null | sed -e 's/\.txt$//' || true; }

cmd_create(){
  local list="$1"
  [ -z "$list" ] && die "Usage: create <list>"
  local f; f="$(list_path "$list")"
  [ -f "$f" ] && die "List '$list' already exists."
  : > "$f"
  echo "Created list '$list'"
}

cmd_delete(){
  local list="$1"; ensure_list_exists "$list"
  rm -f "$(list_path "$list")"
  echo "Deleted list '$list'"
}

cmd_add(){
  local list="$1"; shift || die "Usage: add <list> <text> [ttl]"
  ensure_list_exists "$list"
  local ttl_raw=""
  # last arg could be TTL
  if [ "$#" -ge 2 ] && [[ "${!#}" =~ ^[0-9]+([smhdwSMHDW])?$ ]]; then
    ttl_raw="${!#}"
    text="$*"; text="${text% $ttl_raw}"
  else
    text="$*"
  fi
  text="${text#"${text%%[![:space:]]*}"}"
  text="${text%"${text##*[![:space:]]}"}"
  [ -z "$text" ] && die "add requires text"
  local ttl; ttl=$(parse_ttl "$ttl_raw")
  local now; now=$("$DATE_CMD" +%s)
  printf "0|%s|%s|%s\n" "$now" "$ttl" "$text" >> "$(list_path "$list")"
  echo "Added to '$list': $text (ttl=${ttl}s)"
}

cmd_check(){
  local list="$1"; local idx="$2"; ensure_list_exists "$list"
  local f; f="$(list_path "$list")"
  local tmp; tmp="$(mktemp)"
  awk -F'|' -v n="$idx" 'BEGIN{OFS="|"} NR==n{$1=1} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
  echo "Checked #$idx in '$list'"
}

cmd_uncheck(){
  local list="$1"; local idx="$2"; ensure_list_exists "$list"
  local f; f="$(list_path "$list")"
  local tmp; tmp="$(mktemp)"
  awk -F'|' -v n="$idx" 'BEGIN{OFS="|"} NR==n{$1=0} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
  echo "Unchecked #$idx in '$list'"
}

cmd_edit(){
  local list="$1"; local idx="$2"; shift 2 || die "Usage: edit <list> <index> <text> [ttl]"
  ensure_list_exists "$list"
  local ttl_raw=""
  if [ "$#" -ge 1 ] && [[ "${!#}" =~ ^[0-9]+([smhdwSMHDW])?$ ]]; then
    ttl_raw="${!#}"
    text="$*"; text="${text% $ttl_raw}"
  else
    text="$*"
  fi
  text="${text#"${text%%[![:space:]]*}"}"
  text="${text%"${text##*[![:space:]]}"}"
  [ -z "$text" ] && die "edit requires new text"
  local ttl=""
  if [ -n "$ttl_raw" ]; then ttl=$(parse_ttl "$ttl_raw"); fi
  local f; f="$(list_path "$list")"
  local tmp; tmp="$(mktemp)"
  if [ -n "$ttl_raw" ]; then
    awk -F'|' -v n="$idx" -v t="$text" -v nwttl="$ttl" 'BEGIN{OFS="|"} NR==n{$4=t; $3=nwttl} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
    echo "Edited #$idx in '$list' -> $text (ttl=${ttl}s)"
  else
    awk -F'|' -v n="$idx" -v t="$text" 'BEGIN{OFS="|"} NR==n{$4=t} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
    echo "Edited #$idx in '$list' -> $text"
  fi
}

cmd_remove(){
  local list="$1"; local idx="$2"; ensure_list_exists "$list"
  local f; f="$(list_path "$list")"
  local tmp; tmp="$(mktemp)"
  awk -v n="$idx" 'NR!=n{print}' "$f" > "$tmp" && mv "$tmp" "$f"
  echo "Removed item #$idx from '$list'"
}

cmd_clear(){
  local list="$1"; ensure_list_exists "$list"
  : > "$(list_path "$list")"
  echo "Cleared all items in '$list'"
}

cmd_stats(){
  local list="$1"; ensure_list_exists "$list"
  local f; f="$(list_path "$list")"
  local now; now=$("$DATE_CMD" +%s)
  awk -F'|' -v now="$now" 'BEGIN{done=0;alive=0;killed=0;total=0}
    {
      total++
      status=$1
      created=$2+0
      ttl=$3+0
      if(status==1) done++
      else {
        if(ttl>0 && (now-created)>=ttl) killed++
        else alive++
      }
    }
    END{
      printf "Total: %d\nDone: %d\nAlive (unfinished): %d\nKilled (expired): %d\n", total, done, alive, killed
    }' "$f"
}

# Simple whiptail/dialog wrapper (returns selected string or empty)
ui_input(){
  local title="$1"; local prompt="$2"; local default="${3:-}"
  if [ -n "$WHIPTAL_CMD" ]; then
    if [ "$WHIPTAL_CMD" = "whiptail" ]; then
      $WHIPTAL_CMD --inputbox "$prompt" 10 60 "$default" --title "$title" 3>&1 1>&2 2>&3
    else
      # dialog
      $WHIPTAL_CMD --inputbox "$prompt" 10 60 "$default" 2>/tmp/.$$ && cat /tmp/.$$ || true
    fi
  else
    # fallback CLI
    printf "%s: " "$prompt" >&2
    read -r input
    printf "%s" "$input"
  fi
}

ui_menu(){
  # args: title prompt [tag1 item1 tag2 item2 ...]
  local title="$1"; local prompt="$2"; shift 2
  if [ -n "$WHIPTAL_CMD" ]; then
    if [ "$WHIPTAL_CMD" = "whiptail" ]; then
      $WHIPTAL_CMD --title "$title" --menu "$prompt" 20 70 12 "$@" 3>&1 1>&2 2>&3
    else
      $WHIPTAL_CMD --title "$title" --menu "$prompt" 20 70 12 "$@" 2>/tmp/.$$ && cat /tmp/.$$ || true
    fi
  else
    # fallback CLI: print as numbered list, expect number input
    local i=1
    while [ $# -gt 0 ]; do
      local tag="$1"; local item="$2"; shift 2
      echo "$i) ${item}"
      arr_tag[$i]="$tag"
      i=$((i+1))
    done
    printf "%s " "$prompt" >&2
    read -r sel
    echo "${arr_tag[$sel]:-}"
  fi
}

ui_yesno(){
  local title="$1"; local prompt="$2"
  if [ -n "$WHIPTAL_CMD" ]; then
    if [ "$WHIPTAL_CMD" = "whiptail" ]; then
      $WHIPTAL_CMD --yesno "$prompt" 10 60 --title "$title"
      return $?
    else
      $WHIPTAL_CMD --yesno "$prompt" 10 60 --title "$title"
      return $?
    fi
  else
    printf "%s [y/N]: " "$prompt" >&2
    read -r ans
    case "${ans,,}" in y|yes) return 0;; *) return 1;; esac
  fi
}

# TUI flow
tui_main(){
  while true; do
    # build lists menu
    local items=()
    local i=1
    for f in "$DATA_DIR"/*.txt; do
      [ -e "$f" ] || continue
      name="$(basename "$f" .txt)"
      items+=("$name" "")
      i=$((i+1))
    done
    items+=("create" "Create new list")
    items+=("lists" "Show lists (non-interactive)")
    items+=("quit" "Exit")
    sel="$(ui_menu "Checklists" "Choose a list or action" "${items[@]}")" || sel=""
    [ -z "$sel" ] && break
    case "$sel" in
      quit) break ;;
      create)
        name="$(ui_input "Create list" "List name")"
        [ -z "$name" ] && continue
        cmd_create "$name"
        ;;
      lists)
        cmd_lists
        if [ -z "$WHIPTAL_CMD" ]; then echo "(press Enter to continue)"; read -r _; fi
        ;;
      *)
        # operate on chosen list
        list_menu "$sel"
        ;;
    esac
  done
}

list_menu(){
  local list="$1"
  while true; do
    local file; file="$(list_path "$list")"
    # prepare items for menu: tag=itemindex  text=display
    local now; now=$("$DATE_CMD" +%s)
    local menu_items=()
    local idx=0
    if [ -s "$file" ]; then
      while IFS='|' read -r status created ttl text; do
        idx=$((idx+1))
        killed=0
        if [ -n "$ttl" ] && [ "$ttl" -gt 0 ] && [ $((now - created)) -ge "$ttl" ] && [ "$status" -eq 0 ]; then
          killed=1
        fi
        if [ "$status" -eq 1 ]; then
          mark="[x]"
        else
          mark="[ ]"
        fi
        display="$idx. $mark $text"
        [ "$killed" -eq 1 ] && display="$display (killed)"
        menu_items+=("$idx" "$display")
      done < "$file"
    fi
    menu_items+=("add" "Add item")
    menu_items+=("edit" "Edit item")
    menu_items+=("toggle" "Toggle check/uncheck")
    menu_items+=("remove" "Remove item")
    menu_items+=("clear" "Clear all")
    menu_items+=("stats" "Show stats")
    menu_items+=("back" "Back to lists")
    sel="$(ui_menu "List: $list" "Select item or action" "${menu_items[@]}")" || sel=""
    [ -z "$sel" ] && break
    case "$sel" in
      add)
        text="$(ui_input "Add item" "Item text")"
        [ -z "$text" ] && continue
        ttl="$(ui_input "Add item TTL" "TTL (e.g., 3d, 4h, 10m) or leave empty for none")"
        if [ -z "$ttl" ]; then
          cmd_add "$list" "$text"
        else
          cmd_add "$list" "$text" "$ttl"
        fi
        ;;
      edit)
        idx="$(ui_input "Edit item" "Index to edit")"
        [ -z "$idx" ] && continue
        newt="$(ui_input "Edit item" "New text")"
        [ -z "$newt" ] && continue
        newttl="$(ui_input "Edit item TTL" "New TTL or leave empty to keep")"
        if [ -z "$newttl" ]; then
          cmd_edit "$list" "$idx" "$newt"
        else
          cmd_edit "$list" "$idx" "$newt" "$newttl"
        fi
        ;;
      toggle)
        idx="$(ui_input "Toggle item" "Index to toggle")"
        [ -z "$idx" ] && continue
        # find status: if 1 -> uncheck, else check
        status="$(awk -F'|' -v n="$idx" 'NR==n{print $1}' "$(list_path "$list")" || echo "")"
        if [ "$status" = "1" ]; then cmd_uncheck "$list" "$idx"; else cmd_check "$list" "$idx"; fi
        ;;
      remove)
        idx="$(ui_input "Remove item" "Index to remove")"
        [ -z "$idx" ] && continue
        ui_yesno "Confirm" "Delete item #$idx from $list ?" && cmd_remove "$list" "$idx"
        ;;
      clear)
        ui_yesno "Confirm" "Clear all items in $list?" && cmd_clear "$list"
        ;;
      stats)
        cmd_stats "$list"
        if [ -z "$WHIPTAL_CMD" ]; then echo "(press Enter to continue)"; read -r _; fi
        ;;
      back)
        break
        ;;
      *)
        # maybe user selected an index directly to view details
        if [[ "$sel" =~ ^[0-9]+$ ]]; then
          idx="$sel"
          # show item line
          sed -n "${idx}p" "$(list_path "$list")" | awk -F'|' -v now="$("$DATE_CMD" +%s)" '{
            status=$1; created=$2; ttl=$3; text=$4;
            killed=(ttl>0 && (now-created)>=ttl && status==0);
            mark=(status==1?"[x]":"[ ]");
            printf "%s %s\n", mark, text;
            if(killed) printf "(killed)\n";
          }'
          # wait for Enter if no whiptail
          [ -z "$WHIPTAL_CMD" ] && { echo "(press Enter)"; read -r _; }
        fi
        ;;
    esac
  done
}

# CLI dispatcher (if user passed args)
if [ $# -ge 1 ]; then
  cmd="$1"; shift || true
  case "$cmd" in
    lists|ls) cmd_lists ;;
    create) [ $# -ge 1 ] || die "Usage: create <list>"; cmd_create "$1" ;;
    delete) [ $# -ge 1 ] || die "Usage: delete <list>"; cmd_delete "$1" ;;
    list|show) [ $# -ge 1 ] || die "Usage: list <list>"; render_list_to_stdout "$1" ;;
    add) [ $# -ge 2 ] || die "Usage: add <list> <text> [ttl]"; cmd_add "$@" ;;
    check) [ $# -eq 2 ] || die "Usage: check <list> <index>"; cmd_check "$@" ;;
    uncheck) [ $# -eq 2 ] || die "Usage: uncheck <list> <index>"; cmd_uncheck "$@" ;;
    edit) [ $# -ge 3 ] || die "Usage: edit <list> <index> <text> [ttl]"; cmd_edit "$@" ;;
    remove) [ $# -eq 2 ] || die "Usage: remove <list> <index>"; cmd_remove "$@" ;;
    clear) [ $# -eq 1 ] || die "Usage: clear <list>"; cmd_clear "$1" ;;
    stats) [ $# -eq 1 ] || die "Usage: stats <list>"; cmd_stats "$1" ;;
    *) die "Unknown command: $cmd" ;;
  esac
  exit 0
fi

# No args: launch TUI or CLI main menu
if [ -n "$WHIPTAL_CMD" ]; then
  tui_main
else
  # Simple CLI menu loop (fallback)
  echo "whiptail/dialog not found — running CLI menu. Use 'checklist help' for commands."
  while true; do
    echo
    echo "1) Choose list"
    echo "2) Create list"
    echo "3) Show lists"
    echo "4) Quit"
    printf "Choice: "
    read -r choice
    case "$choice" in
      4) break ;;
      3) cmd_lists ;;
      2)
        printf "List name: "; read -r nm
        cmd_create "$nm"
        ;;
      1)
        echo "Available lists:"; cmd_lists
        printf "List to open: "; read -r lname
        if [ -z "$lname" ]; then continue; fi
        list_menu "$lname"
        ;;
      *) echo "Invalid" ;;
    esac
  done
fi
