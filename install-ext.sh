# shellcheck shell=bash

# not POSIX so can't use `set -o`
shopt -s inherit_errexit

# (the little playfulness with IFS and array expansion is to enable these to be multi-line *with* indent)
hint()  { local IFS=$'\n'; args="$*"; printf '\e[1;36mhint:\e[0m %b\n' "${args//$'\n'/$'\n'      }" >&2; }
info()  { local IFS=$'\n'; args="$*"; printf '\e[1;34minfo:\e[0m %b\n' "${args//$'\n'/$'\n'      }" >&2; }
warn()  { local IFS=$'\n'; args="$*"; printf '\e[1;33mwarn:\e[0m %b\n' "${args//$'\n'/$'\n'      }" >&2; }
error() { local IFS=$'\n'; args="$*"; printf '\e[1;31merror:\e[0m %b\n' "${args//$'\n'/$'\n'       }" >&2; }

if ! [[ -v 1 ]]; then
    echo -e '\e[1mUsage\e[0m: install-vscode-ext <publisher.extname[@version]> [marketplace]'
    exit 1
fi

# check that the arg has the format `publisher.name` or publisher.name@version` (where version free-form)
if ! [[ "$1" =~ ^([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)(@(.+))?$ ]]; then
    error "extension name must be in the format \e[1m'publisher.ext-name'\e[0m or \e[1m'publisher.ext-name@version'\e[0m"
    exit 1
fi

publisher="${BASH_REMATCH[1]}"
name="${BASH_REMATCH[2]}"
versionWasSet="${BASH_REMATCH[4]:+1}"; versionWasSet="${versionWasSet:-0}"
version="${BASH_REMATCH[4]:-latest}" # [3] is `@1.2.3`, [4] is `1.2.3`

mktplc="${2:-microsoft}"

# the nix expression the user should add to their shell declaration to use this extension.
# because bash doesn't have any way to have global variables across subshells, this has to
# be a file that getNixExt/getMktplcExt write to
nixExprAdviceFile=$(mktemp)
trap 'rm -f "$nixExprAdviceFile"' EXIT

getNixExt() {
    info 'trying to get the extension from nixpkgs...'

    # if nixpkgs isn't in the nix path, then append it so that we can use it later
    if ! [[ "${NIX_PATH:-}" =~ "nixpkgs=" ]]; then
        # shellcheck disable=SC2154 # it's set by writeShellApplication
        local NIX_PATH="nixpkgs=$nixpkgsPath"
    fi

    local rawPath
    if ! rawPath="$(nix-build --no-out-link --expr '(import <nixpkgs> {}).vscode-extensions."'"$publisher"'"."'"$name"'" or {}')"; then
        # if the build failed immediately (instead just having leaving `rawPath` empty), that means
        # the extension _does_ exist but is either unfree/broken/...
        return 2
    fi

    # if rawPath was empty, it means we nix-build didn't build anything (it eval'd `or {}`),
    # which means there were no nix-packaged equivalent of this extension
    if [[ "$rawPath" == "" ]]; then
        return 1
    fi

    # return the path to the *actual* extension folder
    echo "$rawPath/share/vscode/extensions/$publisher.$name"

    echo "pkgs.vscode-extensions.$publisher.$name" > "$nixExprAdviceFile"
}

getMktplcExt() {
    computeNixAdvice() {
        resolvedVersion="$(jq --raw-output '.version' "$unpackedPath/extension/package.json")"
        mktplcRef='publisher = "'"$publisher"'"; name = "'"$name"'"; version = "'"$resolvedVersion"'"'
        case "$mktplc" in
            microsoft)
                echo 'pkgs.vscode-utils.extensionFromVscodeMarketplace { '"$mktplcRef"'; hash = "'"$vsixHash"'"; }'
                ;;
            open-vsx)
                echo "TODO: nixpkgs doesn't support open-vsx at all :("
                ;;
        esac
    }

    info "trying to get the extension from the $mktplc marketplace..."

    local url pname vsixInfo vsixPath unpackedPath
    case "$mktplc" in
        microsoft)
            url="https://$publisher.gallery.vsassets.io/_apis/public/gallery/publisher/$publisher/extension/$name/$version/assetbyname/Microsoft.VisualStudio.Services.VSIXPackage"
            ;;
        open-vsx)
            if ! \
                url="$(
                    curl --silent \
                        -L "https://open-vsx.org/api/$publisher/$name/universal/$version" \
                        -A 'nixVSCodeExtHook/1.0.0' -H 'Accept: application/json' \
                        | jq --raw-output --exit-status '.files.download'
                )";
            then
                error "extension \e[1m'$publisher.$name@$version'\e[0m does not exist on open-vsx"
                return 1
            fi
            ;;
        *)
            error "unknown marketplace '$mktplc'"
            return 1
            ;;
    esac

    pname="vscode-extension-$publisher.$name-$version"

    if ! vsixInfo="$(nix-prefetch-url --print-path --name "$pname.vsix" "$url")"; then
        error "couldn't fetch extension \e[1m'$publisher.$name@$version'\e[0m from marketplace '$mktplc'"
        return 1
    fi

    vsixHash="$(nix-hash --to-sri --type sha256 "$(echo "$vsixInfo" | head -n1)")"
    vsixPath="$(echo "$vsixInfo" | tail -n1)"

    # now that we have the vsix, unpack it to get the extension files
    unpackedPath="$(nix-prefetch-url --unpack --print-path --name "$pname" "file://$vsixPath" | tail -n1)"

    # once the vsix unpacked, the extension is in `extension/`, not at the root
    echo "$unpackedPath/extension"
    computeNixAdvice > "$nixExprAdviceFile"
}

getExtPath() {
    # only try to fetch a nix-packaged version IF the user didn't specify a version
    if ! (( versionWasSet )) && storePath="$(getNixExt)"; then
        echo "$storePath"
        return
    elif (( $? != 2 )); then # getNixExt returns 2 if the extension was unfree/broken/etc.
        if storePath="$(getMktplcExt)"; then
            echo "$storePath"
            return
        else
            error "couldn't find or download extension $publisher.$name@$version on the $mktplc marketplace"
            return 1
        fi
    else
        # we should only get here when getNixExt said that the extension is unfree/broken
        return 1
    fi
}

extPath="$(getExtPath)"

info "installing the extension for the current vscode..."
_installVscodeExtension "$extPath" "$TMPDIR/vscode-extensions/$name"
_generateGlobalVscodeExtManifest "$TMPDIR/vscode-extensions"
_installVscodeExtension "$extPath" "$TMPDIR/vscode-oss-extensions/$name"
_generateGlobalVscodeExtManifest "$TMPDIR/vscode-oss-extensions"

echo -e "\e[1;32minstalled '\e[39m$publisher.$name\e[32m' successfully!\e[0m"

nixExprAdvice="$(cat "$nixExprAdviceFile")"
# shellcheck disable=SC2016
hint 'if you want to permanently add this extension to your devshell,' \
     'append the following expression to the `vscodeExtensions` list:' \
     "  \e[36m${nixExprAdvice//$'\n'/$'\n'  }\e[0m" # print the code with an indent
