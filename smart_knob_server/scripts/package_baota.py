"""Build a source-only upload bundle; excludes credentials, databases and audio."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED


def main() -> None:
    server = Path(__file__).resolve().parents[1]
    target = server / "data" / "deploy" / "spotlight-server-baota.zip"
    target.parent.mkdir(parents=True, exist_ok=True)
    files = [server / name for name in ("run_server.py", "prepare_server.py", "provision_device.py", "requirements.txt")]
    files += list((server / "app").rglob("*.py"))
    files += list((server / "deploy").glob("*"))
    with ZipFile(target, "w", compression=ZIP_DEFLATED) as archive:
        for source in sorted(files):
            if source.is_file():
                archive.write(source, source.relative_to(server).as_posix())
    with ZipFile(target) as archive:
        assert archive.testzip() is None
        assert not any(name == ".env" or name.startswith(("data/", "tests/")) for name in archive.namelist())
        print(f"DEPLOY_PACKAGE_OK files={len(archive.namelist())} bytes={target.stat().st_size}")
    print(target)


if __name__ == "__main__":
    main()
