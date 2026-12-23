# Sourced by the other scripts: strict mode, messages and option parsing.
set -euo pipefail
export LC_ALL=C

say() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
die() { say "ERROR: $*" >&2; exit 1; }

# parse_args "opt1 opt2 ..." "$@": sets a variable per --opt value / --opt=value (dashes -> _);
# all are required, though a value may be empty. -h prints the script's header comment.
parse_args() {
  local known=" $1 " key value opt
  shift
  while (($#)); do
    case "$1" in
      -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 0 ;;
      --*=*) key=${1%%=*}; value=${1#*=}; shift ;;
      --*) (($# > 1)) || die "$1 needs a value"; key=$1; value=$2; shift 2 ;;
      *) die "unexpected argument: $1" ;;
    esac
    key=${key#--}
    [[ $known == *" $key "* ]] || die "unknown option --$key"
    printf -v "${key//-/_}" '%s' "$value"
  done
  for opt in $known; do
    opt=${opt//-/_}
    [[ -v $opt ]] || die "missing option --${opt//_/-}"
  done
}
