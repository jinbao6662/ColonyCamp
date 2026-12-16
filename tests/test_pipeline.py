from __future__ import annotations
import json
import math
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
GAME = ROOT / 'game'
sys.path.insert(0, str(GAME / 'tools/pipeline'))
sys.path.insert(0, str(ROOT / 'tools'))
import common as C
import export_data
import export_moves
import import_art
import generate_placeholders as placeholders

class DataTests(unittest.TestCase):
    def test_sheet_matches_committed_data(self):
        report = C.Report()
        rows, _ = C.read_sheet(C.XLSX_PATH, report)
        records = C.build_records(rows, report)
        self.assertFalse(report.errors)
        disk = json.loads(Path(C.SPECIES_JSON).read_text(encoding='utf-8'))
        self.assertEqual(records, disk['species'])
        self.assertEqual(len(records), disk["count"])
        self.assertEqual(len({r['key'] for r in records}), len(records))

    def test_moves_match_committed_data(self):
        built = export_moves.build()
        disk = json.loads((GAME / 'data/moves.json').read_text(encoding='utf-8'))
        self.assertEqual(built['moves'], disk['moves'])
        self.assertEqual(built['count'], disk['count'])
        self.assertTrue(all(m['power'] > 0 and m['cd'] > 0 and m['range'] > 0 for m in built['moves']))

    def test_duplicate_rejected(self):
        report = C.Report()
        rows = [{'key':'1', '__row__':3}, {'key':'0001', '__row__':4}]
        records = C.build_records(rows, report)
        self.assertEqual(len(records), 1)
        self.assertTrue(any('重复' in e.message for e in report.errors))

    def test_no_overwrite_on_validation_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            s, m = Path(tmp)/'species.json', Path(tmp)/'manifest.json'
            s.write_text('original species'); m.write_text('original manifest')
            rows = [{'key':'0001'}, {'key':'0001'}]
            with patch.object(C, 'read_sheet', return_value=(rows, [])), patch.object(C, 'SPECIES_JSON', str(s)), patch.object(C, 'MANIFEST_JSON', str(m)):
                self.assertEqual(export_data.export(verbose=False), 1)
            self.assertEqual(s.read_text(), 'original species')
            self.assertEqual(m.read_text(), 'original manifest')

    def test_check_only_does_not_write(self):
        with patch.object(C, 'write_json') as write:
            self.assertEqual(export_data.export(check_only=True, verbose=False), 0)
            write.assert_not_called()

    def test_finite_numbers(self):
        for val in (float('inf'), -float('inf'), float('nan')):
            self.assertFalse(C._to_int(val)[1]); self.assertFalse(C._to_float(val)[1])

    def test_reject_path_traversal(self):
        for key in ('../outside', 'x/y', 'x\\y', 'C:outside', '.', ''):
            self.assertFalse(C.valid_asset_key(key), key)
        self.assertTrue(C.valid_asset_key('0001-alt'))
        for p in ('res://art/species/../bad.png', 'C:/secret.png', 'res://art/species/a\\b.png', 'res://art/species/abc.txt'):
            self.assertFalse(C.valid_portrait(p), p)
        self.assertTrue(C.valid_portrait('res://art/species/0001.png'))

    def test_import_art_rejects_traversal_before_open(self):
        with self.assertRaises(ValueError):
            import_art.process('does-not-exist.png', '../escape')

    def test_scale_bounds(self):
        record = C.build_records([{'key':'0001', 'size_mult':9}])[0]
        self.assertEqual(record['size_mult'], 1.5)

    def test_unknown_fields_preserved(self):
        record = C.build_records([{'key':'0001','__extra__': {'自定义':'测试'}}])[0]
        self.assertEqual(record['extra'], {'自定义':'测试'})

    def test_atomic_json_and_nonfinite_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)/'data.json'
            C.write_json(str(p), {'测试': 42})
            self.assertEqual(json.loads(p.read_text(encoding='utf-8')), {'测试':42})
            before = p.read_bytes()
            with self.assertRaises(ValueError):
                C.write_json(str(p), {'bad': math.nan})
            self.assertEqual(p.read_bytes(), before)
            self.assertEqual(list(Path(tmp).iterdir()), [p])

class ArtTests(unittest.TestCase):
    def test_all_placeholder_images(self):
        for slug in placeholders.PALETTES:
            with Image.open(GAME/'art/placeholders'/f'{slug}.png') as im:
                self.assertEqual(im.size, (128,128))
                self.assertEqual(im.mode, 'RGBA')
                self.assertEqual(im.getpixel((0,0))[3], 0)
                self.assertGreater(im.getpixel((64,64))[3], 0)
                self.assertEqual(im.tobytes(), placeholders.make_marker(slug).tobytes())

    def test_real_art_import(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root/'source.png'
            im = Image.new('RGBA',(80,100)); im.paste((210,120,50,255),(10,15,70,95)); im.save(src)
            dst = root/'output'
            with patch.object(C,'ART_SPECIES',str(dst)):
                result = import_art.process(str(src),'0001',world_h=128,no_bg=True,verbose=False)
            self.assertTrue((dst/'0001.png').is_file())
            with Image.open(dst/'0001_world.png') as world:
                self.assertGreater(world.height,0); self.assertLessEqual(world.height,128)
                self.assertEqual(world.mode,'RGBA')
            self.assertEqual(result['key'],'0001')

    def test_all_existing_images_decode(self):
        for p in (GAME/'art').rglob('*.png'):
            with Image.open(p) as im:
                im.verify()

    def test_gdscript_utf8(self):
        for p in (GAME/'scripts').glob('*.gd'):
            content = p.read_text(encoding='utf-8')
            self.assertNotIn('\x00',content)
            self.assertTrue('extends ' in content)

if __name__ == '__main__':
    unittest.main()
