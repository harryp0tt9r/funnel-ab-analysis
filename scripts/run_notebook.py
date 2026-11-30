from pathlib import Path

import nbformat
from nbclient import NotebookClient

root = Path(__file__).resolve().parents[1]
source = root / "notebooks" / "registration_ab.ipynb"
notebook = nbformat.read(source, as_version=4)
client = NotebookClient(notebook, timeout=120, resources={"metadata": {"path": str(root)}})
client.execute()
nbformat.write(notebook, root / "build" / source.name)
