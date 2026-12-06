from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def test_workshop_snapshot_never_compiles_preview_ratings():
    source = (ROOT / "client/lua/ge/extensions/raceprepBJR.lua").read_text()
    snapshot = source.split("M.snapshot=function()", 1)[1].split("actions.draft=function", 1)[0]
    for forbidden in ("previewRating", "previewTree", "loadJbeam", "previewTick"):
        assert forbidden not in snapshot


def test_saved_preview_setting_remains_explicitly_opt_in():
    source = (ROOT / "client/ui/modModules/raceprepBJR/raceprepBJR.js").read_text()
    assert "vm.piPreview=false;try{vm.piPreview=localStorage.getItem('raceprep.piPreview')==='true';" in source
    assert "state.piPreviewGate?.passed" not in source
