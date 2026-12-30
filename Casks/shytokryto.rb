cask "shytokryto" do
  version "0.1.0"
  sha256 "2bfb41d03f29c549c32bb957309ff86d2618026ac8a9e32799bcb290e11f7864"

  url "https://github.com/twelve-months/shytokryto/releases/download/v#{version}/shytokryto.dmg"
  name "shytokryto"
  desc "Split-tunneling controller for macOS powered by sing-box and mihomo"
  homepage "https://github.com/twelve-months/shytokryto"

  # Prevent Homebrew from overwriting the app outside the in-app verified updater.
  auto_updates true
  depends_on macos: :sequoia
  depends_on formula: [
    "sing-box",
    "mihomo",
  ]

  app "shytokryto.app"

  caveats <<~EOS
    Core routing engines (sing-box, mihomo) and app updates are managed securely inside shytokryto.
    On first launch of ad-hoc signed releases, clear the Gatekeeper quarantine attribute if prompted:
      xattr -cr /Applications/shytokryto.app

    Pin core formulae to prevent unverified updates:
      brew pin sing-box mihomo

    Before removing with `brew uninstall --cask shytokryto`, first remove daemons, pf Kill Switch, LaunchAgent, and brew locks cleanly via:
      shytokryto uninstall
  EOS
end
