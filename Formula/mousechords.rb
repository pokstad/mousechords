class Mousechords < Formula
  desc "Remaps extra mouse buttons to keyboard shortcuts on macOS"
  homepage "https://github.com/pokstad/mousechords"
  license "MIT"

  head "https://github.com/pokstad/mousechords.git", branch: "main"

  # When you create a tagged release, replace the head block above with:
  #   url "https://github.com/pokstad/mousechords/archive/refs/tags/v1.0.0.tar.gz"
  #   sha256 "<run: curl -sL <url> | shasum -a 256>"
  #   version "1.0.0"

  def install
    system "swiftc", "-O", "MouseChords.swift", "-o", "mousechords"
    bin.install "mousechords"
    etc.install "mousey.json" => "mousey.json.example"
  end

  service do
    run [opt_bin/"mousechords", "translate"]
    keep_alive true
    process_type :interactive
    log_path "/tmp/mousechords.out.log"
    error_log_path "/tmp/mousechords.err.log"
  end

  def caveats
    <<~EOS
      Grant Accessibility permission to #{opt_bin}/mousechords:
        System Settings → Privacy & Security → Accessibility

      First install — copy the starter config to your home directory:
        cp #{etc}/mousey.json.example ~/.mousey.json
    EOS
  end
end
