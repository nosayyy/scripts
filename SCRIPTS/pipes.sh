#!/bin/sh
# pipes.sh: Animated pipes terminal screensaver. POSIX sh port.
# Based on https://github.com/pipeseroni/pipes.sh

VERSION=1.3.0

M=32768   # LCG modulus / max random + 1
p=1       # number of pipes
f=75      # frame rate
s=13      # probability of straight fitting (1 in s)
r=2000    # characters limit (0 = unlimited)
t=0       # iteration counter for -r
w=80      # terminal width
h=24      # terminal height

# ---------------------------------------------------------------------------
# Pseudo-random number generator (POSIX shells lack $RANDOM)
# Simple LCG with full period for modulus 2^15.
# ---------------------------------------------------------------------------
RAND=${RANDOM:-$$}
RAND=$(( RAND % 32768 ))
RAND=$(( (RAND * 5 + 1) % 32768 ))
RAND=$(( (RAND * 5 + 1) % 32768 ))
RAND=$(( (RAND * 5 + 1) % 32768 ))

# ---------------------------------------------------------------------------
# Pipe character sets. Each set contains 16 chars; index = v*16 + l*4 + n
# where l is incoming direction and n is outgoing direction.
# 0: up, 1: right, 2: down, 3: left
# ---------------------------------------------------------------------------
nsets=0

add_set() {
    eval "sets_$nsets=\$1"
    nsets=$((nsets + 1))
}

add_set '┃┏ ┓┛━┓  ┗┃┛┗ ┏━'
add_set '│╭ ╮╯─╮  ╰│╯╰ ╭─'
add_set '│┌ ┐┘─┐  └│┘└ ┌─'
add_set '║╔ ╗╝═╗  ╚║╝╚ ╔═'
add_set '|+ ++-+  +|++ +-'
add_set '|/ \/-\  \|/\ /-'
add_set '.. ....  .... ..'
add_set '.o oo.o  o.oo o.'
add_set '-\ /\|/  /-\/ \|'     # railway
add_set '╿┍ ┑┚╼┒  ┕╽┙┖ ┎╾'     # knobby pipe

# Selected types and colors
nV=0  # number of selected types
nC=0  # number of selected colors

# Switches
RNDSTART=0
BOLD=1
NOCOLOR=0
KEEPCT=0
EXITING=0

STTY_SAVE=
SLEEP_FRAC=0
SLEEP_ARG=


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
is_N() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

is_hex() {
    case "$1" in
        ''|*[!0-9A-Fa-f]*) return 1 ;;
        *) return 0 ;;
    esac
}

hex_to_dec() {
    _hx=$1
    _hd=0
    while [ -n "$_hx" ]; do
        _hc=${_hx%"${_hx#?}"}
        _hx=${_hx#?}
        case "$_hc" in
            [0-9]) _hv=$_hc ;;
            a|A) _hv=10 ;; b|B) _hv=11 ;; c|C) _hv=12 ;;
            d|D) _hv=13 ;; e|E) _hv=14 ;; f|F) _hv=15 ;;
            *) return 1 ;;
        esac
        _hd=$(( _hd * 16 + _hv ))
    done
    HEX_RESULT=$_hd
}

pearg() {
    printf '%s: -%s invalid argument -- %s; %s\n' \
           "$0" "$arg" "$OPTARG" "$*" >&2
}

# Detect whether fractional `sleep` works. Sets SLEEP_FRAC=1 and
# SLEEP_ARG to the fractional seconds string. Called once at startup and
# whenever f changes.
update_sleep_arg() {
    if [ "$SLEEP_FRAC" = 1 ]; then
        SLEEP_ARG=$(awk -v fps="$f" 'BEGIN { printf "%.4f", 1.0 / fps }')
    else
        # Whole-second fallback: at least 1 second, rounded up from 1/f
        _v=$(( (1000 / f + 999) / 1000 ))
        [ "$_v" -lt 1 ] && _v=1
        SLEEP_ARG=$_v
    fi
}

detect_frac_sleep() {
    if sleep 0.001 2>/dev/null; then
        SLEEP_FRAC=1
    else
        SLEEP_FRAC=0
    fi
}

# Non-blocking peek: does stdin have a byte available?
# `read -t 0` returns success if data is ready (bash, dash, ksh, mksh,
# busybox ash). We use it only for the control keys, never for pacing.
read_key() {
    KEY=
    if read -r -t 0 2>/dev/null; then
        IFS= read -r -t 0.01 KEY 2>/dev/null || KEY=
    fi
}


print_help() {
    _name=${0##*/}
    _cgap=$(printf '%*s' $((15 - ${#COLORS})) '')
    cat <<HELP
Usage: $_name [OPTION]...
Animated pipes terminal screensaver.

  -p [1-]               number of pipes (D=1)
  -t [0-$((nsets - 1))]              pipe type (D=0)
  -t c[16 chars]        custom pipe type
  -c [0-$COLORS]${_cgap}pipe color INDEX (TERM=$TERM), can be
                        hexadecimal with '#' prefix
                        (D=-c 1 -c 2 ... -c 7 -c 0)
  -f [20-100]           framerate (D=75)
  -s [5-15]             going straight probability, 1 in (D=13)
  -r [0-]               reset after (D=2000) characters, 0 if no reset
  -R                    randomize starting position and direction
  -B                    no bold effect
  -C                    no color
  -K                    keep pipe color and type when crossing edges
  -h                    print this help message
  -v                    print version number

Controls: P/O straight prob, F/D framerate, B bold, C color,
          K keep-ct, any other key quits.

Note: -t and -c can be used more than once.
HELP
}


# ---------------------------------------------------------------------------
# Option parsing
# ---------------------------------------------------------------------------
parse() {
    OPTIND=1
    while getopts "p:t:c:f:s:r:RBCKhv" arg; do
        case $arg in
            p)
                if is_N "$OPTARG" && [ "$OPTARG" -gt 0 ]; then
                    p=$OPTARG
                else
                    pearg 'must be an integer and greater than 0'
                    return 1
                fi
                ;;
            t)
                case "$OPTARG" in
                    c????????????????)
                        eval "V_$nV=\$nsets"
                        nV=$((nV + 1))
                        add_set "${OPTARG#?}"
                        ;;
                    *)
                        if is_N "$OPTARG" && [ "$OPTARG" -lt "$nsets" ]; then
                            eval "V_$nV=\$OPTARG"
                            nV=$((nV + 1))
                        else
                            pearg "must be an integer and from 0 to $((nsets - 1)); or a custom type"
                            return 1
                        fi
                        ;;
                esac
                ;;
            c)
                case "$OPTARG" in
                    '#'*)
                        if ! is_hex "${OPTARG#?}"; then
                            pearg 'unrecognized hexadecimal string'
                            return 1
                        fi
                        hex_to_dec "${OPTARG#?}"
                        if [ "$HEX_RESULT" -ge "$COLORS" ]; then
                            pearg "hexadecimal must be from #0 to #$(printf '%X' $((COLORS - 1)))"
                            return 1
                        fi
                        eval "C_$nC=\$HEX_RESULT"
                        nC=$((nC + 1))
                        ;;
                    *)
                        if is_N "$OPTARG" && [ "$OPTARG" -lt "$COLORS" ]; then
                            eval "C_$nC=\$OPTARG"
                            nC=$((nC + 1))
                        else
                            pearg "must be an integer and from 0 to $((COLORS - 1)); or a hexadecimal string with # prefix"
                            return 1
                        fi
                        ;;
                esac
                ;;
            f)
                if is_N "$OPTARG" && [ "$OPTARG" -ge 20 ] && [ "$OPTARG" -le 100 ]; then
                    f=$OPTARG
                else
                    pearg 'must be an integer and from 20 to 100'
                    return 1
                fi
                ;;
            s)
                if is_N "$OPTARG" && [ "$OPTARG" -ge 5 ] && [ "$OPTARG" -le 15 ]; then
                    s=$OPTARG
                else
                    pearg 'must be an integer and from 5 to 15'
                    return 1
                fi
                ;;
            r)
                if is_N "$OPTARG"; then
                    r=$OPTARG
                else
                    pearg 'must be a non-negative integer'
                    return 1
                fi
                ;;
            R) RNDSTART=1 ;;
            B) BOLD=0 ;;
            C) NOCOLOR=1 ;;
            K) KEEPCT=1 ;;
            h) print_help; exit 0 ;;
            v) printf '%s %s\n' "${0##*/}" "$VERSION"; exit 0 ;;
            *) return 1 ;;
        esac
    done

    shift $((OPTIND - 1))
    if [ $# -gt 0 ]; then
        printf '%s: illegal arguments -- %s; no arguments allowed\n' \
               "$0" "$*" >&2
        return 1
    fi
    return 0
}


# ---------------------------------------------------------------------------
# Terminal management
# ---------------------------------------------------------------------------
cleanup() {
    EXITING=1
    # Drain pending input (bounded)
    _dn=0
    while [ "$_dn" -lt 100 ]; do
        IFS= read -r -t 0.001 _ 2>/dev/null || break
        _dn=$((_dn + 1))
    done
    tput reset 2>/dev/null
    tput rmcup 2>/dev/null
    tput cnorm 2>/dev/null
    if [ -n "$STTY_SAVE" ]; then
        stty "$STTY_SAVE" 2>/dev/null
    else
        stty sane 2>/dev/null
    fi
    printf '%s' "$SGR0"
    exit 0
}


resize() {
    w=$(tput cols 2>/dev/null)
    h=$(tput lines 2>/dev/null)
    case "$w" in ''|*[!0-9]*|0) w=80 ;; esac
    case "$h" in ''|*[!0-9]*|0) h=24 ;; esac
}


init_screen() {
    STTY_SAVE=$(stty -g 2>/dev/null)
    stty -echo -icanon min 1 time 0 2>/dev/null
    tput smcup 2>/dev/null
    tput civis 2>/dev/null
    tput clear 2>/dev/null
    trap cleanup HUP TERM
    resize
    trap resize WINCH
}


# ---------------------------------------------------------------------------
# Pipe initialization
# ---------------------------------------------------------------------------
init_pipes() {
    _ci=0
    _vi=0
    if [ "$KEEPCT" = 0 ]; then
        RAND=$(( (RAND * 5 + 1) % 32768 ))
        _ci=$(( nC * RAND / M ))
        RAND=$(( (RAND * 5 + 1) % 32768 ))
        _vi=$(( nV * RAND / M ))
    fi
    _i=0
    while [ "$_i" -lt "$p" ]; do
        eval "n_$_i=0"
        if [ "$RNDSTART" = 1 ]; then
            RAND=$(( (RAND * 5 + 1) % 32768 ))
            eval "l_$_i=$(( RAND % 4 ))"
            RAND=$(( (RAND * 5 + 1) % 32768 ))
            eval "x_$_i=$(( w * RAND / M ))"
            RAND=$(( (RAND * 5 + 1) % 32768 ))
            eval "y_$_i=$(( h * RAND / M ))"
        else
            eval "l_$_i=0"
            eval "x_$_i=$(( w / 2 ))"
            eval "y_$_i=$(( h / 2 ))"
        fi
        eval "v_$_i=\${V_$_vi}"
        eval "c_$_i=\${E_$_ci}"
        _ci=$(( (_ci + 1) % nC ))
        _vi=$(( (_vi + 1) % nV ))
        _i=$((_i + 1))
    done
}


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
    tput -T "$TERM" sgr0 >/dev/null 2>&1 || return 1

    COLORS=$(tput colors 2>/dev/null)
    [ -n "$COLORS" ] && [ "$COLORS" -gt 0 ] 2>/dev/null || COLORS=8
    SGR0=$(tput sgr0)
    SGR_BOLD=$(tput bold)

    detect_frac_sleep

    parse "$@" || return $?

    # Default types if none given
    if [ "$nV" -eq 0 ]; then
        V_0=0
        nV=1
    fi
    # Default colors if none given
    if [ "$nC" -eq 0 ]; then
        C_0=1; C_1=2; C_2=3; C_3=4
        C_4=5; C_5=6; C_6=7; C_7=0
        nC=8
    fi

    # Build escape-code table E_0 .. E_(nC-1)
    _i=0
    while [ "$_i" -lt "$nC" ]; do
        eval "_c=\${C_$_i}"
        _e=$SGR0
        if [ "$BOLD" = 1 ]; then
            _e="${_e}${SGR_BOLD}"
        fi
        if [ "$NOCOLOR" = 0 ]; then
            _e="${_e}$(tput setaf "$_c" 2>/dev/null)"
        fi
        eval "E_$_i=\$_e"
        _i=$((_i + 1))
    done

    # Flatten all sets into flat_0 .. flat_(nsets*16-1)
    _flat_n=0
    _si=0
    while [ "$_si" -lt "$nsets" ]; do
        eval "_str=\$sets_$_si"
        _j=0
        while [ "$_j" -lt 16 ]; do
            if [ -n "$_str" ]; then
                _ch=${_str%"${_str#?}"}
                _str=${_str#?}
            else
                _ch=' '
            fi
            eval "flat_$_flat_n=\$_ch"
            _flat_n=$((_flat_n + 1))
            _j=$((_j + 1))
        done
        _si=$((_si + 1))
    done

    update_sleep_arg

    init_screen
    init_pipes

    trap 'EXITING=1' INT

    while [ "$EXITING" = 0 ]; do
        read_key

        case "$KEY" in
            P) if [ "$s" -lt 15 ]; then s=$((s + 1)); fi ;;
            O) if [ "$s" -gt 3  ]; then s=$((s - 1)); fi ;;
            F) if [ "$f" -lt 100 ]; then f=$((f + 1)); update_sleep_arg; fi ;;
            D) if [ "$f" -gt 20 ]; then f=$((f - 1)); update_sleep_arg; fi ;;
            B) BOLD=$(( (BOLD + 1) % 2 )) ;;
            C) NOCOLOR=$(( (NOCOLOR + 1) % 2 )) ;;
            K) KEEPCT=$(( (KEEPCT + 1) % 2 )) ;;
            '') ;;
            *) break ;;
        esac

        _i=0
        while [ "$_i" -lt "$p" ]; do
            eval "_l=\${l_$_i}"
            eval "_x=\${x_$_i}"
            eval "_y=\${y_$_i}"

            # Move in current direction
            if [ $((_l % 2)) -ne 0 ]; then
                _x=$(( _x - _l + 2 ))
            else
                _y=$(( _y + _l - 1 ))
            fi

            # On edge crossing: change color/type unless KEEPCT
            if [ "$KEEPCT" = 0 ] && \
               { [ "$_x" -ge "$w" ] || [ "$_x" -lt 0 ] || \
                 [ "$_y" -ge "$h" ] || [ "$_y" -lt 0 ]; }; then
                RAND=$(( (RAND * 5 + 1) % 32768 ))
                _ci=$(( nC * RAND / M ))
                eval "c_$_i=\${E_$_ci}"
                RAND=$(( (RAND * 5 + 1) % 32768 ))
                _vi=$(( nV * RAND / M ))
                eval "v_$_i=\${V_$_vi}"
            fi

            # Warp around edges
            _x=$(( (_x + w) % w ))
            _y=$(( (_y + h) % h ))

            # Choose next direction: straight with prob (s-1)/s, turn otherwise
            RAND=$(( (RAND * 5 + 1) % 32768 ))
            _n=$(( s * RAND / M - 1 ))
            if [ "$_n" -lt 0 ]; then
                RAND=$(( (RAND * 5 + 1) % 32768 ))
                _n=$(( _l + 2 * (RAND % 2) - 1 ))
            else
                _n=$_l
            fi
            _n=$(( (_n + 4) % 4 ))

            # Render the pipe segment
            eval "_c=\${c_$_i}"
            eval "_v=\${v_$_i}"
            _idx=$(( _v * 16 + _l * 4 + _n ))
            eval "_char=\${flat_$_idx}"
            printf '\033[%d;%dH%s%s' \
                   $((_y + 1)) $((_x + 1)) "$_c" "$_char"

            eval "x_$_i=$_x"
            eval "y_$_i=$_y"
            eval "l_$_i=$_n"

            _i=$((_i + 1))
        done

        # Reset screen after r characters
        if [ "$r" -gt 0 ] && [ $((t * p)) -ge "$r" ]; then
            tput reset 2>/dev/null
            tput civis 2>/dev/null
            t=0
        else
            t=$((t + 1))
        fi

        # Stable frame pacing — independent of keyboard input
        sleep "$SLEEP_ARG"
    done

    cleanup
}

main "$@"
