#!/bin/bash
# Lists what this worktree left on the Mac: apps and widget extensions registered from it, preview
# copies installed from it, the data of its preview and live copies, processes of its builds, and the
# built apps in build/, which macOS registers again while they are on disk.
# Usage: scripts/cleanup.sh [--remove]
#        scripts/cleanup.sh --stale [--remove]
# --stale is for worktrees that are gone: it lists registrations, from anywhere, whose build is no
# longer on disk. With --remove it unregisters them, and deletes no files.
# Exits 1 when something is left, 2 when it cannot tell. The real app and its data are never touched.
# Run it while build/ is still there: the copies are known by what was built into it.
set -euo pipefail

stale=
if [ "${1:-}" = --stale ]; then stale=yes; shift; fi
case "$#:${1:-}" in
  0: | 1:--remove) ;;
  *) echo "Usage: scripts/cleanup.sh [--stale] [--remove]" >&2; exit 2 ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd -P)
lsregister=${LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}
real_id=dev.fleetwidget.app
tab=$'\t'
shopt -s nullglob

key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2> /dev/null || true; }

# Identifiers and groups end up in paths that get removed, so anything with another shape is ignored.
# Identifiers are lowercased: the file system ignores case, and the real app's guard must too.
lower() { tr '[:upper:]' '[:lower:]' <<< "$1"; }
id_of() {
  local id
  id=$(lower "$(key "$1" CFBundleIdentifier)")
  [[ ! $id =~ ^dev\.fleetwidget\.[a-z0-9-]+(\.widget)?$ ]] || printf '%s' "${id%.widget}"
}
group_of() {
  local group
  group=$(key "$1" AppGroup)
  [[ ! $group =~ ^[A-Za-z0-9]+\.dev\.fleetwidget\.shared(\.[A-Za-z0-9-]+)?$ ]] || printf '%s' "$group"
}

# A container that macOS keeps with only its own record in it holds no data.
holds_data() {
  [ -e "$1" ] || return 1
  local files
  files=$(find "$1" ! -type d ! -name .com.apple.containermanagerd.metadata.plist 2> /dev/null) || return 0
  [ -n "$files" ]
}

# A build stamp is a number. Anything else is left out.
stamp_of() {
  local stamp
  stamp=$(key "$1" PreviewStamp)
  [[ ! $stamp =~ ^[0-9]+$ ]] || printf '%s' "$stamp"
}

# The real app, its containers, preferences and config, refused by path as well as by name.
real_path() {
  local path home
  path=$(lower "$1")
  home=$(lower "$HOME")
  case $path in
    "$home/applications/fleetwidget.app" | "$home/applications/fleetwidget.app/"* | \
      "$home/library/group containers/"*.dev.fleetwidget.shared | \
      "$home/library/containers/dev.fleetwidget.app" | "$home/library/containers/dev.fleetwidget.app."* | \
      "$home/library/preferences/dev.fleetwidget.app."* | \
      "$home/library/application support/fleetwidget"*) return 0 ;;
  esac
  return 1
}

# "identifier<tab>path" for each of this app's registrations.
registrations() {
  "$lsregister" -dump | awk '
    /^-----/ { path = "" }
    /^path:/ { sub(/^path: +/, ""); sub(/ \(0x[0-9a-f]+\)$/, ""); path = $0 }
    /^identifier:/ && path != "" && NF == 2 {
      id = tolower($2)
      if (id ~ /^dev\.fleetwidget\./) print id "\t" path
    }
  '
}

scan_stale() {
  local registered id path
  registered=$(registrations) || return 2
  while IFS=$tab read -r id path; do
    # The real app is never touched, there or not.
    [ -n "$path" ] && [ ! -e "$path" ] && ! real_path "$path" || continue
    printf 'stale\t%s\n' "$path"
  done <<< "$registered"
}

# Prints one "kind<tab>value" line for each thing that is left, and "refused<tab>name" for what it
# will not touch.
scan() {
  local registered app path id group stamp name pid command
  registered=$(registrations) || return 2

  # What copies from elsewhere use: their identifiers and their groups.
  local ids=() groups=() stamps=" " installed=() others=" " other_groups=" "
  # Any copy that is not this worktree's counts, whatever its identifier or name looks like.
  theirs() {
    local id
    id=$(lower "$(key "$1" CFBundleIdentifier)")
    others+="${id%.widget} "
    other_groups+="$(lower "$(key "$1" AppGroup)") "
  }
  while IFS=$tab read -r id path; do
    [[ $path == "$root/"* ]] || continue
    printf 'registered\t%s\n' "$path"
    [[ ! $id =~ ^dev\.fleetwidget\.[a-z0-9-]+(\.widget)?$ ]] || ids+=("${id%.widget}")
  done <<< "$registered"

  while IFS= read -r -d '' app; do
    id=$(id_of "$app")
    [ -n "$id" ] || continue
    ids+=("$id")
    groups+=("$(group_of "$app")")
    stamp=$(stamp_of "$app")
    [ -z "$stamp" ] || stamps+="$id:$stamp "
    [[ $app == *[$'\n\t']* ]] || printf 'bundle\t%s\n' "$app"
  done < <([ ! -d "$root/build" ] || find "$root/build" -type d -name '*.app' -prune -print0)
  # preview.sh notes each stamp it builds, so a copy is still known after its build folder changed.
  # --remove notes the name of each copy it takes apart here too.
  for path in "$root/build/"*.stamps; do
    name=${path##*/}
    # Its data may still be there after `preview --remove` took the app and the build folder.
    [[ ! ${name%.stamps} =~ ^[a-z0-9-]+$ ]] || ids+=("dev.fleetwidget.${name%.stamps}")
    while read -r stamp; do
      [[ ! $stamp =~ ^[0-9]+$ ]] || stamps+="dev.fleetwidget.${name%.stamps}:$stamp "
    done < "$path"
  done

  while IFS= read -r -d '' app; do
    id=$(id_of "$app")
    stamp=$(stamp_of "$app")
    # A name with a tab or a newline would break the list, so such a copy is never taken as ours.
    if [ -n "$id" ] && [ "$id" != "$real_id" ] && [ -n "$stamp" ] && [[ $stamps == *" $id:$stamp "* ]] &&
      [[ ${app%/*} == "$HOME/Applications" && $app != *[$'\n\t']* ]] && ! real_path "$app"; then
      printf 'installed\t%s\n' "$app"
      installed+=("$app")
      ids+=("$id")
      groups+=("$(group_of "$app")")
    else
      theirs "$app"
    fi
  done < <([ ! -d "$HOME/Applications" ] || find -L "$HOME/Applications" -type d -iname '*.app' -print0)
  # A copy built or kept elsewhere with the same identifier or group shares the data.
  local line
  while IFS= read -r line; do
    path=${line#*"$tab"}
    [ -n "$path" ] && [[ $path != "$root/"* ]] && [ -e "$path" ] || continue
    for app in ${installed[@]+"${installed[@]}"}; do
      [[ $path != "$app" && $path != "$app/"* ]] || continue 2
    done
    id=${line%%"$tab"*}
    others+="${id%.widget} "
    theirs "$path"
  done <<< "$registered"

  for id in ${ids[@]+"${ids[@]}"}; do
    if [ "$id" = "$real_id" ]; then
      printf 'refused\t%s\n' "$id"
      continue
    fi
    [[ $others != *" $id "* ]] || continue
    name=${id#dev.fleetwidget.}
    for path in "$HOME/Library/Group Containers/"*".dev.fleetwidget.shared.$name" \
      "$HOME/Library/Containers/$id.widget" "$HOME/Library/Preferences/$id.plist"; do
      [[ $other_groups != *" $(lower "${path##*/}") "* ]] || continue
      ! holds_data "$path" || printf 'data\t%s\n' "$path"
    done
  done
  # A live copy may name its group otherwise than its identifier.
  for group in ${groups[@]+"${groups[@]}"}; do
    if [[ $group == *.dev.fleetwidget.shared ]]; then
      printf 'refused\t%s\n' "$group"
    elif [[ $group == *.dev.fleetwidget.shared.* ]]; then
      name=$(lower "${group##*.dev.fleetwidget.shared.}")
      [[ $other_groups != *" $(lower "$group") "* ]] || continue
      path="$HOME/Library/Group Containers/$group"
      [[ $others == *" dev.fleetwidget.$name "* ]] || ! holds_data "$path" || printf 'data\t%s\n' "$path"
    fi
  done

  while read -r pid command; do
    for app in "$root" ${installed[@]+"${installed[@]}"}; do
      [[ $command != "$app/"* ]] || printf 'process\t%s %s\n' "$pid" "$command"
    done
  done < <(ps -xww -o pid=,command=)
}

[ -z "$stale" ] || scan() { scan_stale; }

found=$(scan) || { echo "Cannot read what is registered with macOS." >&2; exit 2; }
found=$(sort -u <<< "$found")

if [ "${1:-}" = --remove ]; then
  # Processes first, then installed copies and data. Registrations and built apps go last, and stay
  # while data is left: some copies are known only by them.
  data_left=
  # Note each copy's name, as preview.sh does, so its data is still found once its app is gone.
  while IFS=$tab read -r kind value; do
    [[ $kind == registered || $kind == bundle ]] || continue
    id=$(id_of "$value")
    [ -n "$id" ] && [ "$id" != "$real_id" ] || continue
    mkdir -p "$root/build"
    : >> "$root/build/${id#dev.fleetwidget.}.stamps"
  done <<< "$found"
  for wanted in process installed data registered stale bundle; do
    while IFS=$tab read -r kind value; do
      [ "$kind" = "$wanted" ] || continue
      case $kind in
        process) kill "${value%% *}" 2> /dev/null || true ;;
        registered | stale)
          [ -n "$data_left" ] || "$lsregister" -u "$value" > /dev/null 2>&1 || true
          ;;
        installed)
          # Open at login outlives the app, as in preview.sh. A copy without the option is stopped.
          for binary in "$value/Contents/MacOS/"*; do
            perl -e 'alarm 5; exec @ARGV' "$binary" -removeLoginItem YES > /dev/null 2>&1 ||
              echo "No answer about the login item of $value. Look under Login Items in System Settings." >&2
          done
          "$lsregister" -u "$value" > /dev/null 2>&1 || true
          rm -rf "$value"
          ;;
        data)
          real_path "$value" || rm -rf "$value" 2> /dev/null || true
          ! holds_data "$value" || data_left=yes
          ;;
        bundle)
          [ -z "$data_left" ] || continue
          "$lsregister" -u "$value" > /dev/null 2>&1 || true
          rm -rf "$value"
          ;;
      esac
    done <<< "$found"
    [ "$wanted" != process ] || sleep 1
  done
  before=$found
  found=$(scan) || { echo "Cannot read what is registered with macOS." >&2; exit 2; }
  # What was refused may be gone from the second look, such as with its registration. So may data
  # that was written again, with the copy that named it.
  while IFS=$tab read -r kind value; do
    [ "$kind" != data ] || ! holds_data "$value" || found+=$'\n'"data$tab$value"
  done <<< "$before"
  found=$(sort -u <<< "$found"$'\n'"$(grep "^refused$tab" <<< "$before" || true)")
fi

left=0
while IFS=$tab read -r kind value; do
  case $kind in
    '') ;;
    refused)
      # The real app's group starts with the signing team, and this output gets pasted.
      [[ $value != *.dev.fleetwidget.shared ]] || value="<team>.dev.fleetwidget.shared"
      echo "Refused: $value is the real app's. It and its data are left alone." ;;
    *) echo "$kind: $value"; left=1 ;;
  esac
done <<< "$found"
if [ "$left" = 0 ]; then
  if [ -n "$stale" ]; then echo "No stale registration is left."; else echo "Nothing of this worktree is left."; fi
fi
exit "$left"
