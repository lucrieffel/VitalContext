"""Embeds spec/instructions/*.txt into Swift, so every arm runs on the contract's own text.

    python tools/generate-instructions.py

Nothing in the repo read spec/instructions/ before this: both arms used short hard-coded
strings, so no configuration was running on the instructions the contract defines. That is
three scorecard rows and an evaluation-validity problem rather than only a missed fix.

WHY GENERATED CODE RATHER THAN A BUNDLED RESOURCE

`InferenceInstructions.text` is read at three non-throwing `LanguageModelSession` call sites
that cannot fail today. A SwiftPM resource would mean `Bundle.module` and a failure mode at
each of them, and SwiftPM resource paths must sit inside the target directory, so the files
would have to be copied out of spec/ anyway -- two copies that can drift. A generated constant
keeps the call sites as they are, works identically for the app, the console and Linux tests,
and makes drift a test failure: `SpecInstructionsTests` hashes the files on disk and compares.

LINE ENDINGS ARE THE POINT

The contract says "UTF-8, LF line endings, sent byte for byte as the session's instructions"
and records a sha256 per file. On Windows git's autocrlf gives the working tree CRLF, so the
bytes on disk hash to something else entirely. Embedding them as-is would send the model CRLF
text, never match the recorded hash, and -- worse -- produce different embedded text on a Mac
than on Windows. So every file is normalised to LF before it is hashed or embedded.

The text is emitted as an array of lines joined with "\\n" rather than as one Swift multiline
literal: a 190-line document with quotes in it cannot be put in `\"\"\"` safely, and a raw
literal would break on any `\"\"\"#` the prose happens to contain.
"""

import hashlib
import io
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "spec", "instructions")
TARGET = os.path.join(
    ROOT, "Packages", "HealthSemanticCore", "Sources", "InferenceKit",
    "SpecInstructions.generated.swift",
)

# file -> (Swift constant name, the version the contract records for it)
FILES = [
    ("narrator_factpack.txt", "narratorFactPack", "narrator-factpack-17"),
    ("narrator_daily.txt", "narratorDaily", "narrator-daily-9"),
    ("baseline_tool.txt", "baselineTool", "baseline-tool-8"),
]


def swift_lines(text):
    """The text as escaped Swift string literals, one per line."""
    out = []
    for line in text.split("\n"):
        escaped = line.replace("\\", "\\\\").replace('"', '\\"')
        out.append('        "%s",' % escaped)
    return "\n".join(out)


def main():
    parts = [
        "// GENERATED FILE -- do not edit by hand.",
        "//",
        "// Produced by tools/generate-instructions.py from spec/instructions/*.txt.",
        "// Re-run it after changing any of those files; SpecInstructionsTests fails if this",
        "// drifts from them, so a stale copy cannot reach a scored run unnoticed.",
        "//",
        "// Every file is normalised to LF before being embedded and hashed, because the",
        "// contract specifies \"UTF-8, LF line endings, sent byte for byte\" and records a",
        "// sha256 per file -- and on Windows the working tree is CRLF.",
        "",
        "import Foundation",
        "",
        "/// The contract's instruction texts, embedded verbatim.",
        "public enum SpecInstructions {",
    ]

    summary = []
    for filename, constant, version in FILES:
        raw = io.open(os.path.join(SOURCE, filename), "rb").read()
        text = raw.replace(b"\r\n", b"\n").decode("utf-8")
        digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
        summary.append((filename, constant, version, digest, len(text)))

        parts.append("")
        parts.append("    // MARK: %s" % filename)
        parts.append("")
        parts.append("    /// spec/instructions/%s" % filename)
        parts.append("    public static let %s: String = [" % constant)
        parts.append(swift_lines(text))
        parts.append('    ].joined(separator: "\\n")')
        parts.append("")
        parts.append("    /// The version the contract records for %s." % filename)
        parts.append('    public static let %sVersion = "%s"' % (constant, version))
        parts.append("")
        parts.append("    /// sha256 of the LF-normalised file, as the contract records it.")
        parts.append('    public static let %sSHA256 = "%s"' % (constant, digest))

    parts.append("}")
    parts.append("")

    io.open(TARGET, "w", encoding="utf-8", newline="\n").write("\n".join(parts))

    print("wrote %s" % os.path.relpath(TARGET, ROOT))
    for filename, constant, version, digest, length in summary:
        print("  %-24s %-20s %s  %5d chars  ~%d tokens"
              % (filename, version, digest[:16] + "...", length, -(-length // 4)))


if __name__ == "__main__":
    sys.exit(main())
