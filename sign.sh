SIGN_KC="$HOME/Library/Keychains/itchworks-signing.keychain-db"
sign_args() {
  if [ -f "$SIGN_KC" ] && [ -f "$HOME/.itchworks/keychain-pass" ]; then
    security unlock-keychain -p "$(cat "$HOME/.itchworks/keychain-pass")" "$SIGN_KC"
    local id=$(security find-identity -p codesigning "$SIGN_KC" | awk '/"ITchworks"/{print $2; exit}')
    SIGN=(--sign "$id" --keychain "$SIGN_KC")
  else
    SIGN=(--sign -)
  fi
}
