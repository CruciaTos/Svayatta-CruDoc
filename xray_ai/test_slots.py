"""python -m unittest test_slots   (run in xray_ai; CPU, no network, made-up models)"""
import gzip, json, os, unittest
from unittest import mock

import numpy as np

import server, slots
from test_server import Base, JobsTest, b64, png


def model(answer, **kw):
    m = mock.Mock(side_effect=answer if callable(answer) else lambda taken: answer)
    m.model, m.modalities, m.unproven = "made-up", kw.get("modalities", ["OPG"]), True
    return m


def slot(name, answer=None):
    s = slots.empty()[name]
    s.model = model(answer) if answer is not None else None
    return s


BOX = [0.1, 0.2, 0.3, 0.4]


class CheckTest(unittest.TestCase):
    def teeth(self, *items):
        return slot("teeth", {"teeth": list(items)}).answer(None)["teeth"]

    def test_teeth(self):
        got = self.teeth(
            {"tooth": "36", "box": BOX, "confidence": 0.5},
            {"tooth": "36", "box": [0.5, 0.5, 0.7, 0.1], "confidence": 1.0, "outline": [[0, 0], [1.2, 0], [1, 1]]},
            {"tooth": "85", "box": BOX, "confidence": np.float32(0.25)},
            {"tooth": "19", "box": BOX, "confidence": 0.9},                      # not an FDI number
            {"tooth": 36, "box": BOX, "confidence": 0.9},
            {"tooth": "11", "box": [0.1, 0.1, 0, 0.1], "confidence": 0.9},       # no width
            {"tooth": "12", "box": [1.1, 0.1, 0.2, 0.1], "confidence": 0.9},     # outside
            {"tooth": "13", "box": BOX, "confidence": float("nan")},
            {"tooth": "14", "box": BOX, "confidence": True},
            {"tooth": "15", "box": BOX, "confidence": 0.9, "outline": [[0, 0], [1, 1]]},
            {"tooth": "16", "box": BOX, "confidence": 0.9, "outline": [[0, 0]] * 401},
            "36", None)
        self.assertEqual(got, [
            {"tooth": "36", "box": [0.5, 0.5, 0.5, 0.1], "outline": [[0, 0], [1, 0], [1, 1]], "confidence": 0.99},
            {"tooth": "85", "box": BOX, "outline": [], "confidence": 0.25}])
        json.dumps(got)

    def test_a_wrong_shape_is_refused_as_a_whole(self):
        for name, answer in (("teeth", {}), ("teeth", {"teeth": None}), ("teeth", []), ("teeth", "x"),
                             ("films", {"films": {}}), ("scan-report", {"teeth": 3}), ("talk", {"points": None})):
            with self.subTest(name=name, answer=answer), self.assertRaises(ValueError):
                slot(name, answer).answer("some words" if name == "talk" else [])

    def test_films(self):
        f = {"kind": "caries", "label": "  Deep \n caries " + "x" * 80, "tooth": "", "confidence": 0.6, "box": BOX}
        s = slot("films", {"films": [{"image": 1, "findings": [f, {**f, "tooth": "99"}, {**f, "kind": "<b>"}]},
                                     {"image": 0, "findings": []}]})
        got = s.answer(["a", "b"])["films"]
        self.assertEqual([x["image"] for x in got], [0, 1])
        self.assertEqual(got[0]["findings"], [])
        (one,) = got[1]["findings"]
        self.assertTrue(one["label"].startswith("Deep caries x"))
        self.assertEqual((len(one["label"]), one["tooth"]), (60, ""))
        many = slot("films", {"films": [{"image": 0, "findings": [{**f, "confidence": i / 100} for i in range(99)]}]})
        kept = many.answer(["a"])["films"][0]["findings"]
        self.assertEqual((len(kept), kept[0]["confidence"]), (60, 0.98))

    def test_a_film_left_out_or_mixed_up_is_refused(self):
        film = lambda i, found=(): {"image": i, "findings": list(found)}
        for films in ([film(0)], [film(0), film(0)], [film(0), film(2)], [film(0), film(True)],
                      [film(0), film("1")], [film(0), {"image": 1}], [film(0), None]):
            with self.subTest(films=films), self.assertRaises(ValueError):
                slot("films", {"films": films}).answer(["a", "b"])

    def test_scan_report(self):
        t = {"tooth": "36", "missing": False, "roots": 2, "canals": 3, "lesion_mm3": 41.26,
             "findings": [{"kind": "periapical", "confidence": 0.7}, {"kind": 4}]}
        got = slot("scan-report", {"teeth": [
            t, dict(t),
            {**t, "tooth": "46", "missing": True},
            {"tooth": "47", "missing": False},
            {"tooth": "48"},                              # not said whether it is there
            {**t, "tooth": "11", "roots": 0}, {**t, "tooth": "12", "lesion_mm3": 0}, {**t, "tooth": "13", "canals": 1.5},
            {**t, "tooth": "21"}, {**t, "tooth": "21", "missing": True},  # two answers: we do not know
        ]}).answer(None)["teeth"]
        self.assertEqual([x["tooth"] for x in got], ["36", "46", "47"])
        self.assertEqual(got[0], {"tooth": "36", "missing": False, "roots": 2, "canals": 3, "lesion_mm3": 41.3,
                                  "findings": [{"kind": "periapical", "label": "", "confidence": 0.7}]})
        nothing = {"roots": None, "canals": None, "findings": [], "lesion_mm3": None}
        self.assertEqual(got[1], {"tooth": "46", "missing": True, **nothing})
        self.assertEqual(got[2], {"tooth": "47", "missing": False, **nothing})

    def test_talk_shows_only_what_was_really_said(self):
        text = "Your lower tooth is\nbadly decayed.  It will cost four thousand rupees."
        got = slot("talk", {"points": [
            {"topic": "problem", "said": True, "quote": "tooth is badly decayed"},
            {"topic": "cost", "said": True, "quote": "five thousand rupees"},    # not in the text
            {"topic": "risks", "said": True, "quote": ""},
            {"topic": "options", "said": True, "quote": "is"},                   # one word shows nothing
            {"topic": "aftercare", "said": "yes", "quote": "It will cost"},
            {"topic": "weather", "said": True, "quote": "It will cost"}]}).answer(text)["points"]
        no = lambda t: {"topic": t, "said": False, "quote": ""}
        self.assertEqual(got, [{"topic": "problem", "said": True, "quote": "tooth is badly decayed"},
                               no("options"), no("risks"), no("cost"), no("aftercare")])


class CallTest(Base):
    def with_model(self, name, answer, **kw):
        s = slots.empty()
        s[name].model = model(answer, **kw)
        return self.serve(slots=s)

    def test_without_a_model_every_call_says_not_ready(self):
        s = self.serve()
        for path, body in (("teeth", {"image": b64(png()), "modality": "OPG"}), ("films", {"images": [b64(png())]}),
                           ("scan-report", {"job": "x" * 12}), ("talk", {"text": "some words"})):
            self.assertEqual(s.call("POST", f"/v1/{path}", body), (501, {"error": "not ready"}))
            self.assertEqual(s.call("GET", f"/v1/{path}")[0], 405)
            self.assertEqual(s.call("POST", f"/v1/{path}", body, token=None)[0], 401)

    def test_teeth(self):
        s = self.with_model("teeth", {"teeth": [{"tooth": "36", "box": BOX, "confidence": 0.5}]})
        ask = {"image": b64(png()), "modality": "OPG"}
        status, body = s.call("POST", "/v1/teeth", ask)
        self.assertEqual((status, body["model"], body["teeth"][0]["tooth"]), (200, "made-up", "36"))
        self.assertEqual(s.call("POST", "/v1/teeth", {**ask, "modality": "IOPA"})[0], 422)
        self.assertEqual(s.call("POST", "/v1/teeth", {**ask, "image": "???"})[0], 400)
        self.assertEqual(s.call("GET", "/v1/status")[1]["teeth"],
                         {"model": "made-up", "modalities": ["OPG"], "unproven": True})

    def test_an_answer_that_makes_no_sense_never_looks_like_nothing_found(self):
        s = self.with_model("teeth", {"wrong": []})
        self.assertEqual(s.call("POST", "/v1/teeth", {"image": b64(png()), "modality": "OPG"}), (500, {"error": "server"}))

    def test_films(self):
        s = self.with_model("films", lambda films: {"films": [{"image": i, "findings": []} for i in range(len(films))]})
        status, body = s.call("POST", "/v1/films", {"images": [b64(png(64, 48))] * 24})
        self.assertEqual((status, len(body["films"])), (200, 24))
        for images in ([], [b64(png(64, 48))] * 25, "x", [3], None):
            self.assertEqual(s.call("POST", "/v1/films", {"images": images})[0], 400)
        with mock.patch.object(slots, "MAX_FILM_PIXELS", 64 * 48 * 2):
            self.assertEqual(s.call("POST", "/v1/films", {"images": [b64(png(64, 48))] * 3})[0], 413)

    def test_talk(self):
        s = self.with_model("talk", {"points": []})
        self.assertEqual(s.call("POST", "/v1/talk", {"text": "दात किडला आहे"})[0], 200)
        self.assertEqual(s.call("POST", "/v1/talk", {"text": "a" * 60_001})[0], 413)
        for body in ({"text": " "}, {"text": 4}, {}):
            self.assertEqual(s.call("POST", "/v1/talk", body)[0], 400)


class ScanReportTest(Base):
    GEO, post, wait = JobsTest.GEO, JobsTest.post, JobsTest.wait

    def start(self, keep):
        def split(voxels, geo, check):
            labels = np.zeros(voxels.shape, np.uint8)
            labels[4:12, 4:12, 4:12] = 2
            return labels, np.full(voxels.shape, 80, np.uint8)
        runner = mock.Mock(side_effect=split)
        runner.status.return_value, runner.refuse.return_value = {"model": "m"}, ""
        self.jobs, self.seen = server.Jobs(runner, keep=keep), []
        self.addCleanup(self.jobs.close)

        def report(taken):
            self.seen.append(taken)
            return {"teeth": [{"tooth": "36", "missing": False, "roots": 2}]}
        s = slots.empty()
        s["scan-report"].model = model(report)
        self.s = self.serve(jobs=self.jobs, slots=s)

    def test_reads_the_callers_own_finished_scan(self):
        self.start(keep=True)
        scan = np.arange(24 * 20 * 16, dtype="<i2")
        job = self.post(scan)[1]["job"]
        self.wait(job)
        ask = lambda who="alice", j=job: self.s.call("POST", "/v1/scan-report", {"job": j}, token=who)
        status, body = ask()
        self.assertEqual((status, body["teeth"][0]["roots"]), (200, 2))
        np.testing.assert_array_equal(self.seen[0]["scan"].ravel(), scan)
        self.assertEqual(self.seen[0]["labels"].shape, (16, 20, 24))
        self.assertEqual(self.seen[0]["geo"]["origin"], [1, 2, 3])
        self.assertEqual(ask("bob")[0], 404)
        self.assertEqual(ask(j="../../secret")[0], 404)
        self.assertEqual(self.s.call("GET", f"/v1/parts/{job}/scan.npy")[0], 404)  # never handed out
        self.s.call("DELETE", f"/v1/parts/{job}")
        self.assertFalse(os.path.exists(os.path.join(self.jobs.root, job)))
        self.assertEqual(ask()[0], 404)

    def test_the_scan_is_not_kept_without_a_reason(self):
        self.start(keep=False)
        job = self.post()[1]["job"]
        self.wait(job)
        self.assertEqual(os.listdir(os.path.join(self.jobs.root, job)), ["part_lower_jaw.stl"])
        self.assertEqual(self.s.call("POST", "/v1/scan-report", {"job": job})[0], 409)


del JobsTest  # its own tests run in test_server


if __name__ == "__main__":
    unittest.main()
