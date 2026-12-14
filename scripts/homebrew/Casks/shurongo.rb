cask "shurongo" do
  version "0.1.0-beta.8"
  sha256 "2d59ee36708a4d737857de8a8b14759e5498b4e65d09e655ea487490f1c2d4fa"

  url "https://github.com/ponickkhan/Shurongo/releases/download/v#{version}/Shurongo-#{version}-macOS-universal.zip"
  name "Shurongo"
  desc "SSH client with SFTP, Amazon S3 and port forwarding"
  homepage "https://ponickkhan.github.io/Shurongo/"

  depends_on macos: :sonoma

  app "Shurongo.app"

  zap trash: [
    "~/Library/Application Support/Shurongo/Activity",
    "~/Library/Preferences/local.shurongo.workspace.plist",
  ]

  caveats <<~EOS
    Shurongo is ad hoc signed and has not been notarized by Apple.
    First, open Shurongo from Applications. If macOS can't verify the
    developer and you trust this copy, choose
      System Settings → Privacy & Security → Open Anyway
    next to Shurongo and confirm when prompted.
    Stop if macOS reports malware or damage.

    Alternatively, for a trusted copy in /Applications, this command
    removes quarantine from Shurongo and its contents.
      xattr -dr com.apple.quarantine /Applications/Shurongo.app
  EOS
end
