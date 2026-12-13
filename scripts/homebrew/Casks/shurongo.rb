cask "shurongo" do
  version "0.1.0-beta.6"
  sha256 "ea07d3c78dca4f89750cbc3c7e738d289c8728b7b6e4c0952c31731f06a950d2"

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
    If macOS can't verify the developer, check that you trust this copy
    before choosing Open Anyway in System Settings > Privacy & Security.

    Alternatively, for a trusted copy in /Applications, this command
    removes quarantine from Shurongo and its contents.
      xattr -dr com.apple.quarantine /Applications/Shurongo.app
  EOS
end
