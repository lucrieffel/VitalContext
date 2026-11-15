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
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "spec", "instructions")
RULES = os.path.join(ROOT, "spec", "context_routing_rules.json")
TARGET = os.path.join(
    ROOT, "Packages", "HealthSemanticCore", "Sources", "InferenceKit",
    "SpecInstructions.generated.swift",
)

# file -> (Swift constant name, the contract's key for it under
# global.model_input.instructions)
#
# The VERSION IS NOT REPEATED HERE. It used to be, and that is how instructions v18 came to be
# embedded as v17: the version string a run is stamped with came from this list, so bumping the
# text without bumping the list relabels the new instructions as the old ones -- the same defect
# as an arm built with the wrong instructions, one layer down. The contract records the version
# and the sha256 per arm (FP-08), so both are read from it.
FILES = [
    ("narrator_factpack.txt", "narratorFactPack", "semantic"),
    ("narrator_daily.txt", "narratorDaily", "daily"),
    ("baseline_tool.txt", "baselineTool", "baseline_tool"),
]


def contract_instructions():
    """Version and sha256 per arm, as the contract records them. {key: (version, sha256)}"""
    with io.open(RULES, encoding="utf-8") as handle:
        rules = json.load(handle)
    block = rules["global"]["model_input"]["instructions"]
    return {key: (block[key]["version"], block[key]["sha256"]) for _, _, key in FILES}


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

    contract = contract_instructions()
    embedded, drift = [], []
    for filename, constant, key in FILES:
        raw = io.open(os.path.join(SOURCE, filename), "rb").read()
        text = raw.replace(b"\r\n", b"\n").decode("utf-8")
        digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
        version, declared = contract[key]
        if digest != declared:
            drift.append((filename, key, declared, digest))
        embedded.append((filename, constant, version, digest, text))

    # Refuse rather than guess. A file that does not hash to what the contract records is
    # either an unapproved edit or a contract whose hash was not updated with it, and the
    # generator cannot tell which -- so embedding either one would launder the disagreement
    # into every run's instructions_sha256.
    if drift:
        print("REFUSING to generate: a file does not match the contract's sha256.", file=sys.stderr)
        for filename, key, declared, digest in drift:
            print("  %s (global.model_input.instructions.%s)" % (filename, key), file=sys.stderr)
            print("    contract: %s" % declared, file=sys.stderr)
            print("    on disk:  %s" % digest, file=sys.stderr)
        print("Update spec/context_routing_rules.json, or restore the file.", file=sys.stderr)
        return 1

    summary = []
    for filename, constant, version, digest, text in embedded:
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
