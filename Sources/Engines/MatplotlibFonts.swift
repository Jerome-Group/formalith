import Foundation

private let plottingMarkers = ["matplotlib", "pylab", "seaborn", "plot(", "plot (", "scatter(", "hist(", "savefig("]

func refersToPlotting(_ source: String) -> Bool {
    plottingMarkers.contains { source.contains($0) }
}

func notebookRefersToPlotting(_ bytes: Data, kernel: String?) -> Bool {
    guard kernel == nil || kernel == "" || kernel == "python3",
          plottingMarkers.contains(where: { bytes.range(of: Data($0.utf8)) != nil }),
          let notebook = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
          let cells = notebook["cells"] as? [[String: Any]] else { return false }
    if kernel == nil || kernel == "",
       let metadata = notebook["metadata"] as? [String: Any],
       let spec = metadata["kernelspec"] as? [String: Any],
       let name = spec["name"] as? String, !name.isEmpty, name != "python3" { return false }
    return cells.contains { cell in
        guard cell["cell_type"] as? String == "code" else { return false }
        if let source = cell["source"] as? String { return refersToPlotting(source) }
        return (cell["source"] as? [String])?.contains(where: refersToPlotting) ?? false
    }
}

func plotDriver(_ driver: String, prepareFonts: Bool) -> String {
    prepareFonts ? matplotlibFontPreparation + "\n" + driver : driver
}

private let matplotlibFontPreparation = #"""
def _formalith_prepare_font_inventory():
    import hashlib
    import importlib.metadata
    import os
    from pathlib import Path
    import re
    import stat
    import subprocess
    import sys
    import tempfile
    import time

    def private_directory(path):
        path.mkdir(mode=0o700, exist_ok=True)
        info = path.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise OSError("Expected a private font-cache directory.")

    def inventory(directory, max_age=None):
        for entry in sorted(directory.iterdir()):
            if not re.fullmatch(r"fontlist-v[0-9]+(?:\.[0-9]+)*\.json", entry.name):
                continue
            fd = os.open(entry, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_size > 4 * 1024 * 1024:
                    continue
                if max_age is not None and not 0 <= time.time() - info.st_mtime <= max_age:
                    continue
                contents = stream.read(4 * 1024 * 1024 + 1)
                if contents and len(contents) <= 4 * 1024 * 1024:
                    return entry.name, contents
        return None

    try:
        scratch = Path(os.environ["MPLCONFIGDIR"])
        distribution = importlib.metadata.distribution("matplotlib")
        executable = Path(sys.executable).resolve()
        module = Path(distribution.locate_file("matplotlib/font_manager.py")).resolve()
        key = hashlib.sha256(repr((
            sys.executable, sys.version, sys.prefix, executable, executable.stat().st_mtime_ns,
            distribution.version, module, module.stat().st_mtime_ns,
        )).encode()).hexdigest()
        parent = Path.home() / "Library" / "Caches"
        parent.mkdir(parents=True, exist_ok=True)
        shared = parent / "org.jeromegroup.Formalith.Fonts-v1"
        private_directory(shared)
        cache = shared / key
        private_directory(cache)
        cached = inventory(cache, max_age=7 * 24 * 60 * 60)
        if cached is None:
            # Scan in a clean interpreter and directory. The user script never publishes cache entries.
            with tempfile.TemporaryDirectory(dir=scratch.parent) as warmup:
                subprocess.run(
                    [sys.executable, "-I", "-c", "import matplotlib.font_manager"],
                    cwd=warmup, env={**os.environ, "MPLCONFIGDIR": warmup, "MPLBACKEND": "Agg"},
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=30,
                )
                cached = inventory(Path(warmup))
            if cached is None:
                return
            name, contents = cached
            with tempfile.NamedTemporaryFile(dir=cache, delete=False) as staging:
                temporary = Path(staging.name)
                staging.write(contents)
            try:
                os.replace(temporary, cache / name)
            finally:
                temporary.unlink(missing_ok=True)
        name, contents = cached
        scratch.mkdir(mode=0o700)
        (scratch / name).write_bytes(contents)
    except (OSError, subprocess.SubprocessError, importlib.metadata.PackageNotFoundError):
        pass

_formalith_prepare_font_inventory()
del _formalith_prepare_font_inventory
"""#
