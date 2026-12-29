"""python -m unittest test_together   (run in xray_ai; CPU, no network)

The best models (best/reader.py) in the same server as the 3D scans and the calls
whose model comes later."""
import json, os, tempfile, unittest

import numpy as np

import server
from best import reader
from test_server import Base, b64, png

KIND = {"nets": ["n"], "class": 0, "rule": "point", "scale": {}, "cut": 0.4, "points": [[0.4, 0.5], [0.7, 0.8]], "pass": False}


def planted():
    """A Reader that sees one spot, for infection at the root tip and for a wisdom tooth."""
    row = (np.array([[0.4, 0.4, 0.5, 0.5]], np.float32), np.array([0.9], np.float32), np.array([0]))
    return reader.Reader({"model": "opg-2", "kinds": {"periapical": KIND, "impacted": KIND}},
                         {"n": lambda pil: {"": row, "_mirror": row}}, True,
                         sent_as=server.SENT_AS, listed_as=server.LISTED_AS)


class TogetherTest(Base):
    def test_status_names_the_best_models_beside_the_other_calls(self):
        s = self.serve(findings=planted())
        self.assertEqual(s.call("GET", "/v1/status", token=None), (200, {
            "findings": {"model": "opg-2", "modalities": ["OPG"], "kinds": ["periapical", "wisdomTooth"], "unproven": True},
            "ceph": None, "parts": None, "teeth": None, "films": None, "scan-report": None, "talk": None}))

    def test_findings_answer_and_an_empty_slot_stays_not_ready(self):
        s = self.serve(findings=planted())
        ask = {"image": b64(png(2000, 1000)), "modality": "OPG"}
        status, body = s.call("POST", "/v1/findings", ask)
        self.assertEqual((status, body["model"]), (200, "opg-2"))
        self.assertEqual({(f["kind"], f["label"]) for f in body["findings"]}, {("periapical", ""), ("other", "Wisdom tooth")})
        np.testing.assert_allclose(body["findings"][0]["box"], [0.4, 0.4, 0.5, 0.5], atol=1e-3)
        self.assertEqual(s.call("POST", "/v1/teeth", ask), (501, {"error": "not ready"}))

    def test_a_busy_model_says_so(self):
        found = planted()

        def busy(_):
            raise reader.Busy
        found.read = busy
        s = self.serve(findings=found)
        self.assertEqual(s.call("POST", "/v1/findings", {"image": b64(png()), "modality": "OPG"})[0], 503)

    def test_the_best_release_is_chosen_over_the_first_model(self):
        with tempfile.TemporaryDirectory() as d:
            os.mkdir(os.path.join(d, "xray_best"))
            with open(os.path.join(d, "xray_best", reader.NAME), "w", encoding="utf-8") as f:
                json.dump({"model": "opg-2", "kinds": {}, "nets": {}}, f)
            self.assertIsNone(server.open_findings(d, True))  # no kind passed: off, not the old model


if __name__ == "__main__":
    unittest.main()
