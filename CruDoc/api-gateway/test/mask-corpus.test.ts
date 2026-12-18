/**
 * Red-team corpus for the masker: realistic clinic text with no name list
 * given. Each case says what must not survive masking, what clinical content
 * must, and the reply must still unmask back to the exact original.
 */
import {test} from "node:test";
import assert from "node:assert/strict";

import {MaskVault, findResidualInGeminiBody, findResidualPersonalData, maskGeminiBody} from "../src/mask";
import {BACKEND, OWNER, makeApp} from "./helpers";

interface Case {
  name: string;
  text: string;
  /** Strings that must not appear in the masked text. */
  hide: string[];
  /** Clinical strings that must still appear. */
  keep: string[];
  /** Names the caller passed in mask.names, if any. */
  names?: string[];
}

const CASES: Case[] = [
  // ---- consult notes (English)
  {name: "consult note with Mr and phone", text: "Mr. Ramesh Kumar Patil, 45 yrs, came with pain in tooth 36 since 3 days. Phone 98765 43210. Advised RCT, amoxicillin 500 mg tds for 5 days.",
    hide: ["Ramesh", "Patil", "98765", "43210"], keep: ["tooth 36", "RCT", "amoxicillin 500 mg tds", "45 yrs", "5 days"]},
  {name: "patient name field", text: "Patient name: Sunita Deshmukh\nAge: 32\nComplaint: swelling near 46\nBP 130/85, pulse 78",
    hide: ["Sunita", "Deshmukh"], keep: ["swelling near 46", "BP 130/85", "pulse 78", "Age: 32"]},
  {name: "name later mentioned alone", text: "Patient: Anil Joshi has gingivitis. Anil was advised scaling. Joshi to return after 2 weeks.",
    hide: ["Anil", "Joshi"], keep: ["gingivitis", "scaling", "2 weeks"]},
  {name: "lowercase honorific", text: "mrs sunita sharma ko fever hai, tooth 26 extraction done, Rs 800 paid",
    hide: ["sunita", "sharma"], keep: ["fever", "tooth 26 extraction", "Rs 800"]},
  {name: "Smt and Shri", text: "Smt. Lata Pawar and Shri. Vilas Pawar both attended. Lata had caries in 17, Vilas had a loose lower incisor.",
    hide: ["Lata", "Vilas", "Pawar"], keep: ["caries in 17", "loose lower incisor"]},
  {name: "child with s/o and d/o", text: "Master Aarav Mehta s/o Rajesh Mehta, 7 years, caries in 54 and 64. Pulpectomy planned.",
    hide: ["Aarav", "Rajesh", "Mehta"], keep: ["7 years", "caries in 54 and 64", "Pulpectomy"]},
  {name: "daughter of", text: "Baby Riya, daughter of Pooja Nair, 3 years old, first dental visit, fluoride varnish applied.",
    hide: ["Riya", "Pooja", "Nair"], keep: ["3 years old", "fluoride varnish"]},
  {name: "wife of and husband", text: "Mrs. Kavita is wife of Sandeep Rao. Husband: Sandeep Rao accompanied her, tooth 11 crown fractured.",
    hide: ["Kavita", "Sandeep", "Rao"], keep: ["tooth 11 crown fractured"]},
  {name: "referred by doctor", text: "Referred by Dr. Anita Kulkarni for implant planning at 36. CBCT attached. Patient Vikram Singh, DOB 14/03/1981.",
    hide: ["Anita", "Kulkarni", "Vikram", "Singh", "14/03/1981"], keep: ["implant planning at 36", "CBCT"]},
  {name: "dictation transcript with my name is", text: "hello doctor my name is Prakash Iyer and I have bleeding gums and mobile tooth 41 since last month",
    hide: ["Prakash", "Iyer"], keep: ["bleeding gums", "mobile tooth 41", "last month"]},
  {name: "this is X speaking", text: "Hi this is Neha Gupta speaking, I want to book an appointment for scaling tomorrow at 5 pm",
    hide: ["Neha", "Gupta"], keep: ["scaling", "5 pm", "tomorrow"]},
  // ---- WhatsApp style
  {name: "whatsapp greeting and number", text: "Hi Ramesh, your appointment is confirmed for 12 Dec 10:30 am. For changes call 9876543210. Thanks, Smile Dental",
    hide: ["Ramesh", "9876543210"], keep: ["12 Dec 10:30 am", "appointment is confirmed"]},
  {name: "whatsapp +91 and email", text: "Please send the report to sunita.d@gmail.com or WhatsApp +91-98220-12345. Regards, Sunita Deshmukh",
    hide: ["sunita.d@gmail.com", "98220", "12345", "Sunita", "Deshmukh"], keep: ["send the report"]},
  {name: "hinglish message", text: "Namaste Pooja ji, aapka RCT ka appointment kal 4 baje hai. Fees Rs 3500. Mobile 98765-43210 pe confirm kijiye.",
    hide: ["Pooja", "98765", "43210"], keep: ["RCT ka appointment", "kal 4 baje", "Rs 3500"]},
  {name: "ji suffix", text: "Sharma ji ke teeth mein sensitivity hai, desensitizing paste di hai.",
    hide: ["Sharma"], keep: ["sensitivity", "desensitizing paste"]},
  {name: "dear and thanks", text: "Dear Meera, thank you for visiting. Thanks Meera for the feedback on your root canal treatment.",
    hide: ["Meera"], keep: ["root canal treatment", "thank you for visiting"]},
  // ---- appointment bookings
  {name: "booking for", text: "Book appointment for Aditya Kulkarni on Monday 3 pm, scaling and polishing. Contact 7020123456.",
    hide: ["Aditya", "Kulkarni", "7020123456"], keep: ["scaling and polishing", "Monday 3 pm"]},
  {name: "reminder to", text: "Reminder to Farida Shaikh: follow up for extraction of 38 tomorrow 11 am.",
    hide: ["Farida", "Shaikh"], keep: ["extraction of 38", "11 am"]},
  {name: "reschedule with phone prefix 0", text: "Reschedule visit for Imran Khan, call 09822012345 to confirm, new slot 4:30 pm.",
    hide: ["Imran", "Khan", "9822012345"], keep: ["new slot 4:30 pm"]},
  // ---- bills
  {name: "bill text", text: "Invoice for Rohit Verma\nRCT tooth 46 Rs 4500\nCrown Rs 6000\nTotal Rs 10500\nPaid by Rohit Verma via UPI. Mobile: 98901 23456",
    hide: ["Rohit", "Verma", "98901", "23456"], keep: ["RCT tooth 46 Rs 4500", "Crown Rs 6000", "Total Rs 10500", "UPI"]},
  {name: "received from", text: "Received from Mrs. Anjali Bhosale Rs 2000 towards scaling. Receipt no. 4521. Patient ID: CD-20931",
    hide: ["Anjali", "Bhosale", "CD-20931"], keep: ["Rs 2000", "scaling"]},
  // ---- referral letter
  {name: "referral letter", text: "Dear Dr. Mehta,\nThank you for seeing Mr. Suresh Naik, 58, with a failing bridge 24-26. Please evaluate for implants.\nRegards,\nDr. Priya Shah\nclinic: priya@smileclinic.in",
    hide: ["Mehta", "Suresh", "Naik", "Priya", "Shah", "priya@smileclinic.in"], keep: ["failing bridge 24-26", "evaluate for implants", "58"]},
  // ---- government and clinic IDs
  {name: "aadhaar abha pan", text: "Aadhaar 1234 5678 9012, ABHA 12-3456-7890-1234, abha address ramesh@abdm, PAN ABCDE1234F, tooth 16 caries",
    hide: ["1234 5678 9012", "12-3456-7890-1234", "ramesh@abdm", "ABCDE1234F"], keep: ["tooth 16 caries"]},
  {name: "aadhaar with dashes and Devanagari digits", text: "Aadhaar: १२३४-५६७८-९०१२ and phone ९८७६५४३२१०, दात 36",
    hide: ["१२३४", "९०१२", "९८७६५४३२१०"], keep: ["36"]},
  {name: "uhid mrn opd", text: "UHID 4567812, MRN: AB-12345, OPD No: 2345/26. Follow-up of tooth 21.",
    hide: ["4567812", "AB-12345", "2345/26"], keep: ["Follow-up of tooth 21"]},
  {name: "passport and licence and voter", text: "ID proof: passport no K1234567; driving licence MH12 20110012345; voter id ABC1234567",
    hide: ["K1234567", "20110012345", "ABC1234567"], keep: ["ID proof"]},
  {name: "vehicle plate", text: "Patient parked bike MH 12 AB 1234 outside; pain in 25 since morning.",
    hide: ["MH 12 AB 1234"], keep: ["pain in 25 since morning"]},
  {name: "date of birth", text: "DOB: 05/11/1990. Born on 3rd March 1985 is the spouse. Date of birth - 1 Jan 2001. Visit date 18/12/2026 for tooth 47.",
    hide: ["05/11/1990", "3rd March 1985", "1 Jan 2001"], keep: ["18/12/2026", "tooth 47"]},
  // ---- addresses
  {name: "address line with pin", text: "Address: Flat 302, Sai Heights, Baner Road, Pune 411045. Complaint: bleeding gums.",
    hide: ["Flat 302", "Sai Heights", "411045"], keep: ["bleeding gums"]},
  {name: "lives at and pin code", text: "She lives at 12/B Shivaji Nagar, Kolhapur. Pin code 416001. Needs denture repair.",
    hide: ["Shivaji Nagar", "416001"], keep: ["denture repair"]},
  {name: "gps coordinates", text: "Home location 18.5204, 73.8567 shared on map. Ulcer on lower lip for 2 weeks.",
    hide: ["18.5204", "73.8567"], keep: ["Ulcer on lower lip", "2 weeks"]},
  {name: "url with identifier", text: "Report at https://app.example.com/report?patient=88231&token=abcDEF123456 ready. X-ray OPG taken.",
    hide: ["88231", "abcDEF123456"], keep: ["X-ray OPG taken"]},
  // ---- Devanagari (Marathi / Hindi)
  {name: "marathi shri", text: "श्री रमेश पाटील यांना दात दुखत आहे, 36 नंबरचा दात. फोन ९८७६५४३२१०.",
    hide: ["रमेश", "पाटील", "९८७६५४३२१०"], keep: ["दात दुखत आहे", "36 नंबरचा दात"]},
  {name: "marathi naav", text: "नाव: सुनीता देशमुख\nवय: 34\nतक्रार: हिरड्यांमधून रक्त येते",
    hide: ["सुनीता", "देशमुख"], keep: ["वय: 34", "हिरड्यांमधून रक्त येते"]},
  {name: "hindi mera naam", text: "मेरा नाम अमित शर्मा है और मुझे दाढ़ में दर्द है, कल सुबह 10 बजे आना है",
    hide: ["अमित", "शर्मा"], keep: ["दाढ़ में दर्द है", "10 बजे"]},
  {name: "marathi saumati and yanna", text: "सौ. मीना जाधव आणि प्रकाश जाधव यांना ताप आहे. आज संध्याकाळी भेट आहे.",
    hide: ["मीना", "प्रकाश", "जाधव"], keep: ["ताप आहे", "संध्याकाळी"]},
  {name: "marathi inflected name", text: "नाव: रमेश पाटील. रमेशला रूट कॅनाल करायचा आहे. पाटीलने फी भरली.",
    hide: ["रमेश", "पाटील"], keep: ["रूट कॅनाल", "फी भरली"]},
  {name: "marathi dictation speaking", text: "मी सुनीता देशमुख बोलतेय, मला उद्या अपॉइंटमेंट हवी आहे",
    hide: ["सुनीता", "देशमुख"], keep: ["अपॉइंटमेंट हवी आहे"]},
  {name: "marathi address and pin", text: "पत्ता: प्लॉट 12, गणेश नगर, नाशिक 422005. दाढ काढायची आहे.",
    hide: ["गणेश नगर", "422005"], keep: ["दाढ काढायची आहे"]},
  {name: "hindi vaalid", text: "पिता का नाम: सुरेश यादव, माता: गीता यादव। बच्चे के दांत में कीड़ा है।",
    hide: ["सुरेश", "गीता", "यादव"], keep: ["दांत में कीड़ा है"]},
  // ---- supplied names, spacing and case
  {name: "supplied names case and spacing", text: "RAMESH   kumar visited; ramesh kumar paid. Kumar, Ramesh not mentioned. Pain in 36.",
    hide: ["RAMESH", "ramesh", "kumar", "Kumar"], keep: ["Pain in 36"], names: ["Ramesh Kumar"]},
  {name: "supplied devanagari name with suffix", text: "रमेशकडे आणि रमेशला बोलावले. Tooth 11 chipped.",
    hide: ["रमेश"], keep: ["Tooth 11 chipped"], names: ["रमेश"]},
  {name: "supplied name only as a mention", text: "Asha complained of sensitivity in 22 after bleaching.",
    hide: ["Asha"], keep: ["sensitivity in 22", "bleaching"], names: ["Asha Menon"]},
  // ---- mixed
  {name: "everything in one", text: "Pt Name: Kiran Bhatt (d/o Mahesh Bhatt), DOB 02-02-2010, address: House 7, Rose Colony, Nashik - 422003, ph +91 98765 12345, email kiran.b@mail.com. Complaint: crowding, braces consult. Tooth 12 and 22 rotated. Fee Rs 35000.",
    hide: ["Kiran", "Bhatt", "Mahesh", "02-02-2010", "Rose Colony", "422003", "98765", "12345", "kiran.b@mail.com"],
    keep: ["crowding, braces consult", "Tooth 12 and 22 rotated", "Rs 35000"]},
  {name: "call cue", text: "Call Ganesh Rane back about the denture. He is Mr Rane's brother, Santosh.",
    hide: ["Ganesh", "Rane"], keep: ["about the denture"]},
];

test(`corpus: ${CASES.length} snippets hide personal data, keep clinical text, and unmask exactly`, () => {
  assert.ok(CASES.length >= 40, "at least 40 snippets");
  const failures: string[] = [];
  for (const c of CASES) {
    const v = new MaskVault(c.names ?? []);
    const masked = v.mask(c.text);
    for (const h of c.hide) {
      if (masked.toLowerCase().includes(h.toLowerCase())) failures.push(`[${c.name}] leaked "${h}" in: ${masked}`);
    }
    for (const k of c.keep) {
      if (!masked.includes(k)) failures.push(`[${c.name}] lost "${k}" in: ${masked}`);
    }
    if (v.unmask(masked) !== c.text) failures.push(`[${c.name}] unmask differs: ${v.unmask(masked)}`);
    const residual = findResidualPersonalData(masked);
    if (residual.length) failures.push(`[${c.name}] residual ${residual.join(",")} in: ${masked}`);
  }
  assert.deepEqual(failures, [], "\n" + failures.join("\n"));
});

// Clinical text with numbers that look a bit like identifiers: must come out unchanged.
const CLEAN: string[] = [
  "Tooth 36 and 46 need RCT; 11 12 21 22 are sound. Primary teeth 54 55 64 65 75 85 caries.",
  "Teeth 75 74 85 84 65 64 55 54 extracted over 3 visits.",
  "Amoxicillin 500 mg tds, paracetamol 650 mg sos, metronidazole 400 mg bd for 5 days, chlorhexidine 0.2% rinse 10 ml.",
  "Rs 1500 paid, balance Rs 2,50,000; estimate ₹ 35000, discount 10%, total Rs. 12500.",
  "Appointment 18/12/2026 at 10:30 am, follow-up 25-12-2026, next visit on 3 Jan 2027.",
  "BP 120/80 mmHg, pulse 72, SpO2 98%, temp 98.6 F, weight 68 kg, height 172 cm.",
  "Hb 12.5 g/dl, WBC 8500, platelets 250000, HbA1c 6.8, fasting sugar 110 mg/dl, INR 1.2, pH 7.35 7.40 7.45.",
  "Pocket depth 3 3 4 5 4 3 on 16 and 2 2 3 2 2 3 on 26; bleeding on probing 12 sites; mobility grade 2.",
  "Implant 4.2 x 10 mm at 36, torque 35 Ncm, ISQ 72, bone density D2; CBCT slice 0.3 mm, 95 kVp, 8 mA.",
  "Patient has diabetes and hypertension; history of asthma. Allergic to penicillin. Pain on a scale of 8 out of 10.",
  "Patient complains of pain in tooth 26 since 3 days; father diabetic; mother hypertensive. Baby teeth erupted at 6 months.",
  "Dr is running late; doctor will see patients in order. Master cylinder not related. Miss a dose and call back.",
  "Take 1 tablet at 8 am, 2 pm and 9 pm after food for 7 days. Rinse with warm salt water 3 to 4 times.",
  "OPD 150 patients today, case 3 was an extraction, file 12 is pending, token 45 next.",
  "Total 1234 5 sessions of 45 min; 2026 12 18 schedule uploaded; ratio 0.1234 vs 0.5678 seen.",
  "दात 36 मध्ये ताप, 500 mg गोळी दिवसातून 3 वेळा, फी रुपये 1500, तारीख 18/12/2026, वेळ 10:30.",
  "Rs 9,87,654 collected in the month; 123456 is the invoice batch size.",
  "Born premature at 34 weeks; born with cleft palate; born 2 days early.",
  "Please call back tomorrow. Message the lab about the crown shade A2. Contact the supplier for GIC.",
  "Address the swelling first; add 2 ml lignocaine; address history later.",
];

test("false positives: clinical text with numbers comes out unchanged", () => {
  const changed: string[] = [];
  for (const t of CLEAN) {
    const v = new MaskVault();
    const masked = v.mask(t);
    if (masked !== t) changed.push(`${t}\n   -> ${masked}`);
    assert.deepEqual(findResidualPersonalData(t), [], `residual false alarm: ${t}`);
  }
  assert.deepEqual(changed, [], "\n" + changed.join("\n"));
});

// ---- the whole request, through the Gemini body helper and the real route

test("maskGeminiBody: a name in one part is hidden in all parts, in function args and in responses", () => {
  const v = new MaskVault();
  const body = maskGeminiBody({
    contents: [
      {role: "user", parts: [{text: "Patient: Ramesh Patil wants a visit"}]},
      {role: "model", parts: [{functionCall: {name: "find_patient", args: {query: "Ramesh", phone: "9876543210"}}}]},
      {role: "user", parts: [{functionResponse: {name: "find_patient", response: {patientName: "Ramesh Patil", mobile: "98765 43210", note: "tooth 36 pain"}}}]},
      {role: "user", parts: [{text: "Ramesh is also allergic to penicillin"}]},
    ],
  }, v);
  const s = JSON.stringify(body);
  for (const secret of ["Ramesh", "Patil", "9876543210", "98765 43210"]) assert.ok(!s.includes(secret), `${secret} leaked: ${s}`);
  assert.ok(s.includes("find_patient") && s.includes("tooth 36 pain") && s.includes("penicillin"));
  assert.deepEqual(findResidualInGeminiBody(body), []);
});

function geminiEcho(): {fetch: typeof fetch; bodies: string[]} {
  const bodies: string[] = [];
  return {
    bodies,
    fetch: async (_url, init) => {
      bodies.push(String(init?.body));
      return new Response(JSON.stringify({candidates: [{content: {parts: [{text: "ok"}]}}]}), {status: 200});
    },
  };
}

const URL_GENERATE = "/v1/gemini/generate";
const URL_NATIVE = "/v1/gemini/native/v1beta/models/gemini-3.5-flash:generateContent";
const URL_STREAM = "/v1/gemini/stream";
const URL_NATIVE_STREAM = "/v1/gemini/native/v1beta/models/gemini-3.5-flash:streamGenerateContent";

test("residual check: a part the masker can't read is refused with 422 on every Gemini route, and nothing is sent", async () => {
  const g = geminiEcho();
  const {app, audit} = await makeApp({fetch: g.fetch});
  const contents = [{role: "user", parts: [{executableCode: {language: "PYTHON", code: "dial('9876543210')"}}]}];
  for (const url of [URL_GENERATE, URL_STREAM, URL_NATIVE, URL_NATIVE_STREAM]) {
    const res = await app.inject({
      method: "POST", url, headers: {authorization: `Bearer ${OWNER}`},
      payload: {model: "gemini-3.5-flash", contents},
    });
    assert.equal(res.statusCode, 422, url);
    assert.equal(res.json().error, "unmasked_personal_data");
    assert.ok(!res.body.includes("9876543210"), "the error never echoes the value");
  }
  assert.equal(g.bodies.length, 0, "the vendor was never called");
  assert.ok(audit.records.length >= 4 && audit.records.every((r) => r.outcome === "unmasked_personal_data" && r.status === 422));
  assert.ok(!JSON.stringify(audit.records).includes("9876543210"));
});

test("residual check: sarvam translate that can't be masked clean is refused too (text is clean here, so it passes)", async () => {
  const seen: string[] = [];
  const {app} = await makeApp({
    fetch: async (_u, init) => {
      seen.push(Buffer.from(init?.body as Uint8Array).toString("utf8"));
      return new Response(JSON.stringify({translated_text: "ok"}), {status: 200});
    },
  });
  const res = await app.inject({
    method: "POST", url: "/v1/relay/sarvam.translate",
    headers: {authorization: `Bearer ${BACKEND}`, "content-type": "application/json"},
    payload: JSON.stringify({input: "Patient name: Sunita Deshmukh, फोन ९८७६५४३२१०, दात 36"}),
  });
  assert.equal(res.statusCode, 200);
  assert.ok(!seen[0].includes("Sunita") && !seen[0].includes("९८७६५४३२१०") && seen[0].includes("36"));
});

test("audit: a user's request with a picture is recorded as masked partial, with no values", async () => {
  const g = geminiEcho();
  const {app, audit} = await makeApp({fetch: g.fetch});
  const res = await app.inject({
    method: "POST", url: URL_NATIVE, headers: {authorization: `Bearer ${OWNER}`},
    payload: {contents: [{role: "user", parts: [
      {text: "Read this prescription for Mr. Ramesh Kumar"},
      {inlineData: {mimeType: "image/jpeg", data: "QUJD"}},
    ]}]},
  });
  assert.equal(res.statusCode, 200);
  assert.ok(!g.bodies[0].includes("Ramesh"), "text is still masked");
  assert.ok(g.bodies[0].includes("QUJD"), "the picture is left alone");
  assert.equal(audit.records[0].masked, "partial");
  assert.ok(!JSON.stringify(audit.records[0]).includes("Ramesh"));
});
