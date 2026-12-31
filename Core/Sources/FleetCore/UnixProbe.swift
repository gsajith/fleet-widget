import Foundation

/// The script for a remote Mac or Linux machine. It prints the lines that `RemotePC.probe` prints on Windows, and "kind"
/// once. It only reads, and has no here-document, which some shells write to a file.
///
/// `sh` reads its script from the input line by line. The braces make it read all of it before it starts, and then nothing
/// there can take the input. Only folders of the system are in the PATH, the last one that of NixOS.
///
/// The remote `sshd` closes the output when its connection ends. The next print then fails, at most about 5 seconds later, and
/// the loop ends. A connection that drops without a word ends only when that `sshd` gives up on it. Every turn prints once, with all of its lines, so the app never gets half a sample.
///
/// `agentNames` and `hermes` go in as octal numbers, so no shell reads them as code. From there on they are in the
/// environment and in no command line, where the search for Hermes would find its own text.
func unixProbe(for system: RemoteSystem, agentNames: Set<String>, hermes: String?) -> String {
    func data(_ text: String) -> String {
        "$(printf %b '\(text.utf8.map { "\\0" + String($0, radix: 8) }.joined())')"
    }
    return """
        {
        PATH=/usr/bin:/bin:/usr/sbin:/sbin:/run/current-system/sw/bin
        LC_ALL=C
        own=$$
        user=$(id -u)
        agents=\(data(agentNames.sorted().joined(separator: "\n")))
        hermes=\(data(hermes ?? ""))
        export PATH LC_ALL own user agents hermes
        \(system == .macOS ? macFigures : linuxFigures)
        \(agentLines)
        turn=0
        while
          text=$(figures; [ $((turn % 6)) -ne 0 ] || list_agents)
          printf '%s\\n' "$text"
        do
          turn=$((turn + 1))
          sleep 5
        done
        exit
        } < /dev/null 2> /dev/null
        """
}

/// As `ThisMac` reads the Mac it runs on, except for the disk: Finder also counts files that macOS deletes when it needs the
/// room, and no command prints that. Only a laptop has an internal battery. `hw.model` no longer tells. `lsof -b` does not ask file systems,
/// and one that is gone would keep it waiting.
private let macFigures = #"""
    [ "$(uname)" = Darwin ] || exit
    utf8=en_US.UTF-8
    case $(pmset -g batt) in *InternalBattery*) echo 'kind laptop';; *) echo 'kind desktop';; esac
    figures() {
      vm_stat | awk -v total="$(sysctl -n hw.memsize)" '
        /page size of/ { page = $8 }
        /^Pages free:/ { unused += $3; seen++ }
        /^File-backed pages:/ { unused += $3; seen++ }
        /^Pages purgeable:/ { unused += $3; seen++ }
        END { if (page > 0 && total > 0 && seen == 3) printf "ram %.0f %.0f %.0f\n", unused * page / 1024, total / 1024, total }'
      echo vram
      df -kP / | awk 'NR == 2 { printf "disk %.0f\n", $4 * 1024 }'
      sysctl -n kern.boottime | awk -v now="$(date +%s)" '$3 == "=" && $4 > 0 { printf "up %.0f\n", now - $4 }'
    }
    folder() { LC_ALL=$utf8 lsof -a -p "$1" -d cwd -b -Fn | sed -n 's/^n//p'; }
    """#

/// Used is what `free` calls used, which is all that is not available. The installed memory is 0, for not known: only
/// an administrator can read it. The chassis types are those of a laptop, a notebook and what folds or comes off its keyboard.
/// A machine that does not say is a desktop.
private let linuxFigures = #"""
    [ "$(uname)" = Linux ] || exit
    utf8=C.UTF-8
    case $(cat /sys/class/dmi/id/chassis_type) in 8|9|10|14|31|32) echo 'kind laptop';; *) echo 'kind desktop';; esac
    figures() {
      awk '/^MemTotal:/ { total = $2 } /^MemAvailable:/ { free = $2 } END { if (total != "" && free != "") print "ram " free " " total " 0" }' /proc/meminfo
      timeout 3 nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits | awk -F ', *' '
        $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { line = line sprintf(" %.0f %.0f", $1 * 1048576, $2 * 1048576) }
        END { print "vram" line }'
      df -kP / | awk 'NR == 2 { printf "disk %.0f\n", $4 * 1024 }'
      awk '{ sub(/[.].*/, "", $1); print "up " $1 }' /proc/uptime
    }
    folder() { readlink "/proc/$1/cwd"; }
    """#

/// Prints "names" and "agents" as `RemotePC.writeAgents` describes them, for the one list a Mac or Linux has. The list
/// holds the agents, Hermes and what started them, and always process 1 and the probe itself, so a long list of processes is no
/// problem. One of the two is there also on a Linux that hides the processes of others. The list is missing when it could not
/// be read.
///
/// `find_agents` prints that list, a "|" and the agents to name. Those of other users count and get no name, and the naming ends
/// after 10 seconds, so nobody can delay a sample until the app takes the machine for offline. `read_record` prints the seconds since the session got
/// its name, else since it started, then the name and the folder in Claude Code's record, a line each, and nothing when the record is broken.
/// Without a time there `age_of` gives the seconds since the process started. Both programs work on bytes. A character is several in UTF-8,
/// and all but the first of them go before the others are replaced, which gives one "_" as on Windows.
private let agentLines = #"""
    find_agents='
      function started_by_own(pid,  steps) {
        for (; pid in parent && steps < 1000; steps++) { if (pid == ENVIRON["own"]) return 1; pid = parent[pid] }
        return 0
      }
      BEGIN {
        hermes = tolower(ENVIRON["hermes"])
        count = split(ENVIRON["agents"], wanted, "\n")
        for (i = 1; i <= count; i++) { names[wanted[i]] = 1; names[substr(wanted[i], 1, 15)] = 1 }
      }
      $0 == "--" { arguments = 1; next }
      arguments { read = 1; if (index(tolower($0), hermes)) is_hermes[$1] = 1; next }
      $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $4 !~ /^[ZXx]/ {
        pid = $2; order[++last] = pid; parent[pid] = $3; user[pid] = $1
        sub(/^ *[0-9]+ +[0-9]+ +[0-9]+ +[^ ]+ +/, ""); sub(/ +$/, ""); sub(/^.*\//, "")
        program[pid] = $0
      }
      END {
        if (hermes != "" && !read) exit
        keep[1] = 1; keep[ENVIRON["own"]] = 1
        for (i = 1; i <= last; i++) {
          pid = order[i]
          if (pid in is_hermes && !started_by_own(pid)) marked[pid] = 1
          else if (!(program[pid] in names)) continue
          else if (user[pid] == ENVIRON["user"]) agents = agents " " pid
          for (; pid in parent && !(pid in keep); pid = parent[pid]) keep[pid] = 1
        }
        for (i = 1; i <= last; i++) {
          pid = order[i]; name = program[pid]
          if (!(pid in keep)) continue
          gsub(/[\200-\277]/, "", name); gsub(/[^A-Za-z0-9_. -]/, "_", name)
          if (pid in marked) name = ":hermes"
          list = list (list == "" ? "" : "/") pid " " parent[pid] " " name
        }
        if (length(list) <= 32000) print list "|" agents
      }'
    read_record='
      function hex(digits,  value, i) {
        for (i = 1; i <= 4; i++) value = value * 16 + index("123456789abcdef", tolower(substr(digits, i, 1)))
        return value
      }
      function utf8(code) {
        if (code < 32) return " "
        if (code < 128) return sprintf("%c", code)
        if (code < 2048) return sprintf("%c%c", 192 + int(code / 64), 128 + code % 64)
        if (code < 65536) return sprintf("%c%c%c", 224 + int(code / 4096), 128 + int(code / 64) % 64, 128 + code % 64)
        return sprintf("%c%c%c%c", 240 + int(code / 262144), 128 + int(code / 4096) % 64, 128 + int(code / 64) % 64, 128 + code % 64)
      }
      function string(  result, c, code) {
        while ((c = substr(text, at++, 1)) != "\"") {
          if (c == "") { depth = 99; return "" }
          if (c == "\\") {
            c = substr(text, at++, 1)
            if (c == "u") {
              code = hex(substr(text, at, 4)); at += 4
              if (code >= 55296 && code < 56320 && substr(text, at, 2) == "\\u") {
                code = 65536 + (code - 55296) * 1024 + hex(substr(text, at + 2, 4)) - 56320; at += 6
              }
              c = utf8(code)
            } else if (index("bfnrt", c)) c = " "
          }
          result = result c
        }
        return result
      }
      { text = text $0 " " }
      END {
        for (at = 1; at <= length(text);) {
          c = substr(text, at++, 1)
          if (c == "{" || c == "[") depth++
          else if (c == "}" || c == "]") depth--
          else if (c == "\"") { word = string(); if (depth == 1 && key != "") found[key] = word }
          else if (depth == 1 && c == ":") { key = word; number[key] = "" }
          else if (depth == 1 && c == ",") key = ""
          else if (depth == 1 && key != "" && c != " ") number[key] = number[key] c
        }
        if (depth != 0) exit
        since = number["nameSince"]
        if (since !~ /^[1-9][0-9]*$/) since = number["startedAt"]
        if (since ~ /^[1-9][0-9]*$/ && length(since) < 16 && now > 0) printf "%.0f", now - since / 1000
        print ""; print found["name"]; print found["cwd"]
      }'
    age_of() {
      ps -o etime= -p "$1" | awk '/^ *[0-9:-]+ *$/ {
        last = split($1, part, /[-:]/)
        if (last > 1) printf "%.0f", part[last] + 60 * part[last - 1] + 3600 * part[last - 2] + 86400 * part[last - 3]
      }'
    }
    describe() {
      record=$HOME/.claude/sessions/$1.json
      age= name= cwd=
      if [ -f "$record" ] && [ "$(wc -c < "$record")" -lt 65536 ]; then
        cwd=$(awk -v now="$(date +%s)" "$read_record" < "$record")
        age=${cwd%%
    *}
        cwd=${cwd#"$age"}
        cwd=${cwd#?}
        name=${cwd%%
    *}
        cwd=${cwd#"$name"}
        cwd=${cwd#?}
      fi
      case $name in *[!\ ]*) ;; *)
        name=$(folder "$1")
        name=${name:-$cwd}
        name=${name##*/};;
      esac
      age=${age:-$(age_of "$1")}
      printf '%s %s' "${age:--}" "$(printf %s "$name" | head -c 800 | base64 | tr -d '\n')"
    }
    list_agents() {
      list=$({
        LC_ALL=$utf8 ps -A -ww -o uid= -o pid= -o ppid= -o stat= -o comm=
        [ -z "$hermes" ] || { echo --; LC_ALL=$utf8 ps -A -ww -o pid= -o args=; }
      } | awk "$find_agents")
      names=
      end=$(($(date +%s) + 10))
      for pid in ${list#*|}; do
        [ "$(date +%s)" -lt $end ] || break
        about=$(describe "$pid")
        [ "$about" = '- ' ] || names="$names,0 $pid $about"
      done
      [ ${#names} -le 20000 ] || names=
      printf 'names %s\nagents %s\n' "${names#,}" "${list%%|*}"
    }
    """#
