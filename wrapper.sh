# shellcheck shell=bash

basename="$(basename "$0")"

if [[ "$basename" = "codium" ]]; then
    ext_dir="${TMPDIR:-$TMP}/vscode-oss-extensions"
    mktplc="open-vsx"
else
    ext_dir="${TMPDIR:-$TMP}/vscode-extensions"
    mktplc="microsoft"
fi

if [[ ! -d "$ext_dir" ]]; then
    echo "ERROR: vscode setup hook didn't create extension folder" > /dev/stderr
    exit 1
fi

# if this wrapped was called with `--install-extension`, we need to intercept it
# and call our own installer thing instead of letting vscode try to install
# extensions itself.
# to do this, we look at every arg and if one of them is `--install-extension`,
# we call install-vscode-ext with the *next* arg
interceptInstallExt() {
    local e prev=
    for e; do
        # if one of the args is `--`, we just stop parsing here because anything
        # after it will not be an option but an argument
        if [[ "$prev" == "--" ]]; then
            return
        fi

        if [[ "$prev" == "--install-extension" ]]; then
            install-vscode-ext "$e" "$mktplc"
            exit "$?"
        fi

        prev="$e"
    done

    # if `--install-extension` was the last option, then it's an error but wouldn't have been caught by our for-loop
    if [[ "$prev" == "--install-extension" ]]; then
        echo -e "\e[1;31mOption 'install-extension' requires an argument in the format 'publisher.name' or 'publisher.name@version'\e[0m"
        exit 1
    fi
}

interceptInstallExt "$@"

# remove ourselves from the PATH, so that we don't recursively invoke the wrapper
# when trying to launch the real vscode/vscodium
our_path="$(realpath "$(dirname -- "${BASH_SOURCE[0]}")")"
PATH=":$PATH:"
PATH="${PATH//:$our_path:/:}"
PATH="${PATH#:}"
PATH="${PATH%:}"

exec "$basename" --extensions-dir "$ext_dir" --user-data-dir "${TMPDIR:-$TMP}/Code" "$@"

