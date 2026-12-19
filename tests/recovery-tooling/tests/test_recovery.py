import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
def module(name):
    p = ROOT / "scripts" / (name + ".py")
    spec = importlib.util.spec_from_file_location(name, p)
    instance = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(instance)
    return instance
storage = module("storage-backup")
connection = module("validate-connection")
checks = module("check-bundle")

class Response(io.BytesIO):
    status = 200
    def __init__(self, body, url):
        super().__init__(body)
        self.url = url
    def geturl(self): return self.url

class Opener:
    def __init__(self, body): self.body = body
    def open(self, req, timeout):
        assert req.full_url.startswith(storage.PROJECT_URL)
        assert req.get_header("Apikey") == "test-secret"
        assert req.get_method() == "GET"
        return Response(self.body, req.full_url)

class RecoveryTests(unittest.TestCase):
    def test_connection(self):
        valid = "postgresql://postgres.ixoqeiyjhnfyhmhpptnw:synthetic@aws-0-eu-west-1.pooler.supabase.com:5432/postgres"
        self.assertTrue(connection.validate(valid).endswith("?sslmode=require"))
        for url in [valid.replace("5432", "6543"), valid.replace("ixoqeiyjhnfyhmhpptnw","test"),
                    valid+"?sslmode=disable", valid.replace("pooler.supabase.com","example.com")]:
            with self.assertRaises(ValueError): connection.validate(url)

    def test_path(self):
        self.assertEqual(storage.validated_path("avatars","user/my photo.png"),"avatars/user/my%20photo.png")
        for name in ["../x", "a/../x", "/x", "a//b", "a\nb"]:
            with self.assertRaises(ValueError): storage.validated_path("avatars",name)

    def test_size_mismatch_and_duplicate(self):
        item = {"bucket":"avatars","name":"synthetic/test.png","size":3}
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(ValueError):
                storage.export_objects([item],Path(d)/"objects","test-secret",Opener(b"x"))
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(ValueError):
                storage.export_objects([item,item],Path(d)/"objects","test-secret",Opener(b"abc"))

    def test_encryption_roundtrip_and_integrity(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)/"bundle"; root.mkdir()
            item={"bucket":"avatars","name":"synthetic/a.png","size":3}
            manifest=storage.export_objects([item],root/"storage-objects","test-secret",Opener(b"abc"))
            (root/"storage-inventory.json").write_text(json.dumps([item]))
            (root/"storage-manifest.json").write_text(json.dumps(manifest))
            for name in ["roles.sql","schema.sql","data.sql","history_schema.sql","history_data.sql",
                          "managed-schema-diff.sql","managed-schema-reference.sql","source-counts.json","recovery-metadata.json"]:
                (root/name).write_text("synthetic test only")
            (root/"checksums.json").write_text(json.dumps(checks.files(root)))
            checks.check(root)
            home=Path(d)/"gnupg"; home.mkdir(mode=0o700)
            env=dict(os.environ,GNUPGHOME=str(home))
            common=["gpg","--batch","--yes","--no-tty","--pinentry-mode","loopback","--passphrase-fd","0"]
            passphrase=hashlib.sha256(b"synthetic-only").hexdigest().encode()+b"\n"
            plain=Path(d)/"test.tar"; encrypted=Path(d)/"test.tar.gpg"; restored=Path(d)/"restored.tar"
            subprocess.run(["tar","-C",str(root),"-cf",str(plain),"."],check=True,capture_output=True)
            subprocess.run(common+["--symmetric","--cipher-algo","AES256","--output",str(encrypted),str(plain)],
                           check=True,input=passphrase,env=env,capture_output=True)
            subprocess.run(common+["--decrypt","--output",str(restored),str(encrypted)],
                           check=True,input=passphrase,env=env,capture_output=True)
            self.assertEqual(plain.read_bytes(),restored.read_bytes())
            extract=Path(d)/"extract"; extract.mkdir()
            subprocess.run(["tar","-C",str(extract),"-xf",str(restored)],check=True,capture_output=True)
            checks.check(extract)
            (extract/"storage-objects"/manifest[0]["file"]).write_bytes(b"tampered")
            with self.assertRaises(ValueError): checks.check(extract)

if __name__ == "__main__": unittest.main()
