"""Package the editable Picasso document and its screenshot review assets."""

from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


def package(destination, root, files):
    with ZipFile(destination, "w", ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(files):
            archive.write(path, path.relative_to(root))
    with ZipFile(destination) as archive:
        damaged = archive.testzip()
        if damaged is not None:
            raise RuntimeError(f"Invalid ZIP entry: {damaged}")
    print(f"Created {destination.name}: {destination.stat().st_size:,} bytes")


if __name__ == "__main__":
    review = Path(__file__).resolve().parent
    repository = review.parent.parent
    document = repository / "NetUtils.pco"
    project_files = [
        path for path in document.rglob("*")
        if path.is_file() and path.name != ".DS_Store"
        and "QuickLook" not in path.relative_to(document).parts
    ]
    review_files = [
        path for folder in ("after", "before", "captures")
        for path in (review / folder).rglob("*")
        if path.is_file() and path.name != ".DS_Store"
    ]
    review_files.extend(review / name for name in ("README.md", "manifest.json", "index.html"))
    package(review / "NetUtils-Picasso.zip", repository, project_files)
    package(review / "NetUtils-Screenshot-Review.zip", review, review_files)
