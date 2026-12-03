"""Repack the full official flat TeX archive for Tectonic's local ZIP reader."""
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

URL = "https://data1b.fullyjustified.net/tlextras-2022.0r0.tar"
BUNDLE_ID = "6ffe055852f8faf66c0acbe1a7fb27f87b869a90bad1204f3bf4d9683f597c7c"
cache = Path(os.environ.get("LATEXDESK_BUILD_CACHE", Path.home() / "Library/Caches/LaTeXDeskBuild"))
cache.mkdir(parents=True, exist_ok=True)
target = cache / ("texlive-" + BUNDLE_ID + ".zip")
if not target.exists():
    with tempfile.TemporaryDirectory(dir=cache) as stage:
        stage = Path(stage)
        archive = Path(os.environ.get("TECTONIC_TAR", stage / "download.tar"))
        if "TECTONIC_TAR" not in os.environ:
            subprocess.run(["curl","-fLsS","--retry","4","-o",str(archive),URL],check=True)
        if archive.stat().st_size != 2881562112:
            raise ValueError("Incomplete upstream TeX bundle")
        with tarfile.open(archive,"r:") as tar, zipfile.ZipFile(stage/"bundle.zip","w",zipfile.ZIP_DEFLATED,compresslevel=1) as out:
            for member in tar:
                if member.isfile():
                    if "/" in member.name or member.name in (".", ".."):
                        raise ValueError("Expected a flat TeX archive")
                    with tar.extractfile(member) as source, out.open(member.name,"w") as dest:
                        shutil.copyfileobj(source,dest)
        with zipfile.ZipFile(stage/"bundle.zip") as z:
            if z.read("SHA256SUM").decode().strip()!=BUNDLE_ID or len(z.infolist())!=134980:
                raise ValueError("Unexpected upstream TeX bundle")
        os.replace(stage/"bundle.zip",target)
shutil.copyfile(target,sys.argv[1])
