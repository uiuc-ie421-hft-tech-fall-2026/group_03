import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from tools.model_image import validate_manifest,check_image,image_header
from tools.model_spec import ROOT,layout,config


class ModelImageTests(unittest.TestCase):
    def test_model_abi_magic_and_manifest_rejection(self):
        one=layout(abi_version=1);two=layout(abi_version=2)
        self.assertEqual(image_header(one)[:12],b'BITNET1\0\x01\0\0\0')
        self.assertEqual(image_header(two)[:12],b'BITNET2\0\x02\0\0\0')
        with self.assertRaises(ValueError): image_header(dict(two,abi_version=3))
        source=json.loads((ROOT/'model/source.lock.json').read_text())
        manifest=copy.deepcopy(two);manifest.update(source=source,config=config(),image_sha256='0'*64)
        for tensor in manifest['tensors']: tensor['sha256']='0'*64
        validate_manifest(manifest,two,source,config())
        with self.assertRaisesRegex(ValueError,'contract'): validate_manifest(manifest,one,source,config())

    def test_manifest_contract_rejections(self):
        expected=layout(); source=json.loads((ROOT/'model/source.lock.json').read_text()); cfg=config()
        manifest=copy.deepcopy(expected)
        manifest.update(source=source,config=cfg,image_sha256='0'*64)
        for tensor in manifest['tensors']: tensor['sha256']='0'*64
        validate_manifest(manifest,expected,source,cfg)
        for name,edit in [
            ('tensor_address',lambda m:m['tensors'][0].update(offset=8192)),
            ('kv_overlap',lambda m:m['kv_cache'].update(offset=4096)),
            ('source_revision',lambda m:m.update(source={})),
            ('missing_tensor',lambda m:m['tensors'].pop()),
            ('bad_digest',lambda m:m.update(image_sha256='x'*64)),
        ]:
            with self.subTest(name=name):
                changed=copy.deepcopy(manifest); edit(changed)
                with self.assertRaises(ValueError): validate_manifest(changed,expected,source,cfg)

    def test_image_header_payload_and_tensor_integrity(self):
        payload=bytes(range(16))
        manifest=dict(abi_version=1,model_bytes=8192,kv_cache=dict(offset=8192,bytes=4096),
                      tensors=[dict(name='test',offset=4096,bytes=len(payload),sha256=hashlib.sha256(payload).hexdigest())])
        data=image_header(manifest)+payload+bytes(4096-len(payload))
        manifest['image_sha256']=hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as directory:
            image=Path(directory)/'model.bin'; image.write_bytes(data)
            check_image(image,manifest)
            image.write_bytes(data[:-1])
            with self.assertRaisesRegex(ValueError,'size/SHA'): check_image(image,manifest)
            corrupted=bytearray(data); corrupted[4096]^=1; image.write_bytes(corrupted)
            with self.assertRaisesRegex(ValueError,'size/SHA'): check_image(image,manifest)
            changed=copy.deepcopy(manifest); changed['image_sha256']=hashlib.sha256(corrupted).hexdigest()
            with self.assertRaisesRegex(ValueError,'Tensor checksum'): check_image(image,changed)
            corrupted=bytearray(data); corrupted[80]=1; image.write_bytes(corrupted)
            changed['image_sha256']=hashlib.sha256(corrupted).hexdigest()
            with self.assertRaisesRegex(ValueError,'header'): check_image(image,changed)


if __name__=='__main__': unittest.main()
