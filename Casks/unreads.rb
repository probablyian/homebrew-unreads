cask "unreads" do
  version "1.0.1"
  sha256 "c0cc7c6b4b95b381e3f95799080b38669f5b993c07ff2cb84dd1397b2e655ce7"

  url "https://github.com/probablyian/homebrew-unreads/releases/download/v#{version}/Unreads-#{version}.dmg"
  name "Unreads"
  desc "Minimal GitHub notifications in the menu bar"
  homepage "https://github.com/probablyian/homebrew-unreads"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on formula: "gh"
  depends_on macos: :ventura

  app "Unreads.app"

  uninstall quit: "io.github.probablyian.unreads"

  zap trash: "~/Library/Preferences/io.github.probablyian.unreads.plist"

  caveats "Unreads uses the GitHub CLI's login. If you haven't signed in, run: gh auth login"
end
