/**
 * Masks personal identifiers before text goes to an outside AI vendor and
 * puts them back in the vendor's reply.
 *
 * What is recognised (no list from the caller needed):
 *  - Person names, by cue, in English, Hinglish and Devanagari (Hindi/Marathi):
 *    honorifics (Mr, Smt, Dr, श्री, सौ ...), field labels ("Patient name:",
 *    "नाव:"), relations (s/o, wife of, father: ...), "referred by", booking and
 *    billing phrases, greetings, "ji/saheb" suffixes. Once a name is found,
 *    each of its words is masked everywhere else in the same request. Names the
 *    caller lists in `mask.names` are always masked (case/spacing-insensitive).
 *  - Phone numbers (+91, 0, spaces, dashes, Devanagari digits), email, Aadhaar,
 *    ABHA number and address, PAN, passport, driving licence, voter id, vehicle
 *    plate, patient/MRN/UHID/OPD/file/case numbers when cued, date of birth when
 *    cued, postal addresses and PIN codes, GPS coordinates, URLs that carry an
 *    identifier.
 *  - Never masked: clinical content (symptoms, drugs, findings, tooth numbers,
 *    doses, amounts, times, lab values, visit dates).
 *
 * Replacements look like ⟦P1⟧, ⟦PHONE1⟧. The vault that maps them back lives
 * only for one request, in memory: it is never logged, audited or stored.
 *
 * Fail closed: after masking, findResidualPersonalData re-scans the outgoing
 * text with a strict detector; a hit means the request is refused (422
 * unmasked_personal_data) and nothing is sent to the vendor.
 *
 * Masking never touches who the caller is. Identity and clinic come from
 * headers and are checked in admit() before the body is read; this module
 * only ever sees the text parts of a body.
 */
import {GatewayError} from "./errors";
import type {CallerKind} from "./policy";

// ---------------------------------------------------------------------------
// Folding: Devanagari / Arabic-Indic / full-width digits become ASCII digits and
// odd dashes/spaces become plain ones, one character for one, so match
// positions in the folded copy are positions in the original text.
// ---------------------------------------------------------------------------
const DIGIT_BASES = [0x0966, 0x0660, 0x06f0, 0xff10];

function fold(s: string): string {
  return s.replace(/[٠-٩۰-۹०-९０-９‐-―−   ：／]/g, (c) => {
    const code = c.charCodeAt(0);
    for (const base of DIGIT_BASES) if (code >= base && code <= base + 9) return String.fromCharCode(48 + code - base);
    if (code === 0xff1a) return ":";
    if (code === 0xff0f) return "/";
    if (code === 0xa0 || code === 0x2009 || code === 0x202f) return " ";
    return "-";
  });
}

const LB = "(?<![\\p{L}\\p{M}\\p{N}_])";
const RB = "(?![\\p{L}\\p{M}\\p{N}_])";
const SEP = "\\s*[:\\-=.]?\\s*";
const NO = "(?:no\\.?|number|num|#)?";

// ---------------------------------------------------------------------------
// Identifier patterns (run on the folded text)
// ---------------------------------------------------------------------------
// Order matters: ABHA (14 digits) before Aadhaar (12 digits), both before phone (10 digits).
const RE_URL = /(?:https?:\/\/|www\.)[^\s<>"'`⟦⟧)\]]*[^\s<>"'`⟦⟧)\].,;:!?]/giu;
const RE_ABHA_NUM = /(?<!\d)\d{2}[ -]?\d{4}[ -]?\d{4}[ -]?\d{4}(?!\d)/g;
const RE_AADHAAR_CUED = new RegExp(
  `(?<=${LB}(?:aadhaar|aadhar|adhar|adhaar|uidai|uid|आधार)(?:\\s*(?:card|क्रमांक|नंबर|नं|संख्या))?\\s*${NO}${SEP})(?:\\d[ .\\-]?){11}\\d(?!\\d)`, "giu");
const RE_AADHAAR = /(?<!\d)\d{4}[ -]?\d{4}[ -]?\d{4}(?!\d)/g;
const RE_ABHA_ADDR = /(?<![A-Za-z0-9._-])[A-Za-z0-9._-]+@(?:abdm|sbx)(?![A-Za-z0-9.])/gi;
const RE_EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/g;
const RE_PHONE = new RegExp(
  "(?<!\\d)(?:(?:\\+|00)[ ]?91[ .-]?|91[ .-]?(?=[6-9])|0)?(?:[6-9]\\d{9}|[6-9]\\d{4}[ .-]\\d{5}|" +
  "[6-9]\\d{2}[ .-]\\d{3}[ .-]\\d{4}|[6-9]\\d{3}[ .-]\\d{3}[ .-]\\d{3}|[6-9]\\d{2}[ .-]\\d{4}[ .-]\\d{3})(?!\\d)", "g");
const RE_PHONE_CUED = new RegExp(
  `(?<=${LB}(?:tel|telephone|ph\\s*(?:no\\.?|number|#)|mob|mobile|cell|contact(?:\\s*(?:no|number))?|whats\\s*app|landline)\\s*${NO}${SEP})` +
  "\\+?\\d[\\d ().\\-]{5,16}\\d(?!\\d)", "giu");
const RE_PAN = /(?<![A-Z0-9])[A-Z]{5}\d{4}[A-Z](?![A-Z0-9])/g;
const RE_PAN_CUED = new RegExp(`(?<=${LB}pan(?:\\s*card)?\\s*${NO}${SEP})[A-Z]{5}\\d{4}[A-Z](?![A-Za-z0-9])`, "giu");
const RE_PASSPORT = new RegExp(`(?<=${LB}passport\\s*${NO}${SEP})(?=[A-Z0-9]*\\d)[A-Z0-9]{6,9}(?![A-Za-z0-9])`, "giu");
const RE_DL = new RegExp(
  `(?<=${LB}(?:driving\\s*licen[cs]e|licen[cs]e|d\\.?l\\.?)\\s*${NO}${SEP})[A-Z]{2}[ -]?\\d{2}[ -]?(?:\\d{4}[ -]?)?\\d{7}(?!\\d)`, "giu");
const RE_VOTER = new RegExp(`(?<=${LB}(?:voter(?:\\s*id)?|epic|election\\s*card)\\s*${NO}${SEP})[A-Z]{3}\\d{7}(?![A-Za-z0-9])`, "giu");
const RE_VOTER_PLAIN = /(?<![A-Z0-9])[A-Z]{3}\d{7}(?![A-Z0-9])/g;
const RE_PLATE_CUED = new RegExp(
  `(?<=${LB}(?:vehicle|veh|bike|car|scooter|activa|number\\s*plate|plate|reg(?:istration)?)\\s*${NO}${SEP})` +
  "[A-Z]{2}[ -]?\\d{1,2}[ -]?[A-Z]{0,3}[ -]?\\d{4}(?![A-Za-z0-9])", "giu");
const RE_PLATE = /(?<![A-Z0-9])[A-Z]{2}[ -]?\d{2}[ -]?[A-Z]{1,3}[ -]?\d{4}(?![A-Z0-9])/g;
const RE_ID_CUED = new RegExp(
  `(?<=${LB}(?:(?:patient|pt|client|crudoc|case|file|chart|card|folio|record|reg(?:istration)?|enrol+ment)\\s*(?:id|no\\.?|number|num|#)` +
  "|mrn|uhid|opd(?:\\s*(?:id|no\\.?|number|num|#))?|ipd(?:\\s*(?:id|no\\.?|number|num|#))?|hosp(?:ital)?\\s*(?:id|no\\.?))" +
  "\\s*[:\\-=#.]?\\s*)(?=[A-Z0-9/\\-]*\\d)[A-Z0-9][A-Z0-9/\\-]{2,19}(?![A-Za-z0-9])" +
  "(?!\\s*(?:patients?|pts?|visits?|cases?|appointments?|slots?|mins?|minutes?))", "giu");

const MONTH = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*";
const DOB_VALUE =
  "(?:\\d{1,2}\\s?[/.\\-]\\s?\\d{1,2}\\s?[/.\\-]\\s?\\d{2,4}|\\d{4}[/.\\-]\\d{1,2}[/.\\-]\\d{1,2}|" +
  `\\d{1,2}(?:st|nd|rd|th)?[\\s\\-.]*(?:of\\s+)?(?:${MONTH}|[\\p{L}\\p{M}]{3,12})\\.?,?[\\s\\-.]*\\d{2,4}|` +
  `(?:${MONTH})\\.?\\s+\\d{1,2}(?:st|nd|rd|th)?,?\\s+\\d{2,4}|(?:${MONTH})\\.?,?\\s+\\d{4}|(?:in\\s+)?(?:19|20)\\d{2}(?!\\d))`;
const RE_DOB = new RegExp(
  `(?<=${LB}(?:d\\.?o\\.?b\\.?|date\\s+of\\s+birth|birth\\s*date|birthdate|born(?:\\s+on)?|b'?day|birthday|` +
  "जन्म(?:\\s*(?:तारीख|दिनांक|तिथि|तिथी|दिन))?|जन्मतिथि|जन्मदिनांक|जन्मतारीख)" +
  `\\s*[:\\-=.]?\\s*(?:on\\s+|is\\s+)?)${DOB_VALUE}`, "giu");

const RE_GPS_PAIR = /(?<![\d.])(?:geo:)?-?\d{1,3}\.\d{4,}\s*°?\s*[NSns]?\s*[,;/ ]\s*-?\d{1,3}\.\d{4,}\s*°?\s*[EWew]?(?![\d.])/g;
const RE_GPS_CUED = new RegExp(`(?<=${LB}(?:lat(?:itude)?|lng|lon|long(?:itude)?)\\s*[:=]?\\s*)-?\\d{1,3}\\.\\d+`, "giu");
const RE_GPS_DMS = /\d{1,3}\s*°\s*\d{1,2}\s*['′]\s*(?:\d{1,2}(?:\.\d+)?\s*["″]\s*)?[NSEW](?![A-Za-z])/g;

const RE_PIN_CUED = new RegExp(`(?<=${LB}(?:pin(?:\\s*code)?|pincode|zip(?:\\s*code)?|postal\\s*code|पिन(?:\\s*कोड)?|पिनकोड)\\s*[:\\-=.]?\\s*)[1-9]\\d{2}\\s?\\d{3}(?!\\d)`, "giu");
const CITIES = "mumbai|pune|delhi|new delhi|bengaluru|bangalore|hyderabad|chennai|kolkata|ahmedabad|surat|jaipur|lucknow|kanpur|" +
  "nagpur|indore|thane|bhopal|visakhapatnam|patna|vadodara|ghaziabad|ludhiana|agra|nashik|faridabad|meerut|rajkot|varanasi|" +
  "srinagar|aurangabad|amritsar|navi mumbai|prayagraj|allahabad|ranchi|howrah|coimbatore|jabalpur|gwalior|vijayawada|jodhpur|" +
  "madurai|raipur|kota|chandigarh|guwahati|solapur|hubli|mysore|mysuru|kolhapur|sangli|satara|nanded|jalgaon|akola|latur|" +
  "thiruvananthapuram|kochi|goa|panaji|dehradun|noida|gurgaon|gurugram|pimpri|chinchwad|kalyan|vasai|virar|ambernath|badlapur";
const RE_PIN_CITY = new RegExp(`(?<=${LB}(?:${CITIES})[\\s,.\\-]{1,4})[1-9]\\d{2}\\s?\\d{3}(?!\\d)`, "giu");
const RE_PIN_ANY = /(?<![\d.,])[1-9]\d{2}\s?\d{3}(?![\d,]|\.\d)/g;

const ADDRESS_WORDS = new RegExp(
  `${LB}(?:flat|plot|house|h\\.?\\s*no|room|bldg|building|wing|apt|apartments?|road|rd|street|lane|nagar|colony|society|soc|chawl|wadi|peth|marg|chowk|` +
  "galli|gali|sector|phase|taluka|tal|dist|district|village|vill|pincode|pin|vihar|enclave|residency|heights|tower|towers|complex|bungalow|bunglow|" +
  "layout|extension|ward no|मार्ग|रोड|नगर|कॉलनी|कॉलोनी|सोसायटी|सोसाइटी|गल्ली|चौक|पेठ|वाडी|वस्ती|तालुका|जिल्हा|जिला|मोहल्ला|पिन|फ्लॅट|फ्लैट|प्लॉट|बिल्डिंग|इमारत)" +
  `${RB}`, "giu");
// "Address:" needs its colon or dash (so "address the swelling" is left alone); "home address Flat 3" and
// "lives at ..." don't.
const ADDRESS_CUE = new RegExp(
  `(?<!(?:e-?mail|ip|web|mac|abha|clinic|hospital|url|website|wallet)\\s)${LB}(?:(?:addresses|address|addr|add|पत्ता|पता)[ \\t]*[:\\-–][ \\t]*|` +
  "(?:home|residential|permanent|current|billing|postal|mailing|delivery|patient'?s?)[ \\t]+address[ \\t]*[:\\-–]?[ \\t]*|" +
  "(?:resident[ \\t]+of|r/o|resid(?:es|ing)[ \\t]+(?:at|in)|lives?[ \\t]+(?:at|in)|stay(?:s|ing)[ \\t]+(?:at|in)|shifted[ \\t]+to|" +
  "delivery[ \\t]+(?:to|at)|राहतात|राहते|रहते|रहता|रहती|निवासी|वास्तव्यास)" + `${RB}[ \\t]*[:\\-–.]?[ \\t]*)`, "giu");
const ABBREV_BEFORE_DOT = new Set(["no", "rd", "st", "flat", "apt", "opp", "nr", "bldg", "dr", "mr", "mrs", "ms", "shri", "smt", "sec",
  "blk", "ph", "dist", "tal", "po", "ps", "mg", "col", "soc", "gen", "h", "d", "e", "w", "n", "s", "near", "cross", "main", "pl", "ln", "vill", "tq"]);

const MARKER_KINDS = ["P", "PHONE", "EMAIL", "AADHAAR", "ABHA", "ABHA_ADDR", "PAN", "URL", "ADDR", "PIN", "DOB", "ID", "GOVID", "GPS"] as const;
export type MaskKind = typeof MARKER_KINDS[number];
const MARKER_RE = new RegExp(`⟦(?:${[...MARKER_KINDS].sort((a, b) => b.length - a.length).join("|")})\\d+⟧`, "g");

// ---------------------------------------------------------------------------
// Words that are never part of a person's name
// ---------------------------------------------------------------------------
const STOP = new Set((
  // English function words and chat words
  "the and for with you are can all any new see may will book show list find today tomorrow yesterday doctor patient clinic please next last first time " +
  "date free slot dr mr mrs ms shri smt miss master baby sir madam mam maam ma'am dear hi hello hey hii ok okay yes no not none nil na n/a unknown " +
  "thanks thank regards sincerely best kind kindly good morning afternoon evening night welcome sorry also just only about after before during again " +
  "this that these those there here then than what when where which who whom whose how why because while until since from into onto over under " +
  "was were has had have having is am be been being do does did done doing came come comes coming went go goes going said says say asked ask asks " +
  "told tell tells called call calls calling wants want needs need will would shall should could might must let lets got get gets has her his she " +
  "him they them their our your yours mine its it we us me my he of in on at by to as an a or if so but nor yet too very much many more most some " +
  "reported complains complained complaining presents presented referred refer refers sent send sending reply replied booked confirmed cancelled " +
  "rescheduled reschedule cancel confirm reminder remind reminded follow followup follow-up review recall check checkup consultation consult " +
  "monday tuesday wednesday thursday friday saturday sunday mon tue tues wed thu thur thurs fri sat sun " +
  "january february march april may june july august september october november december jan feb mar apr jun jul aug sep sept oct nov dec " +
  // documents and admin words
  "information education consent history details detail record records chart notes note summary profile data form sheet file id number age gender sex " +
  "complaint complaints examination exam diagnosis treatment plan status type category count flow portal app care safety satisfaction feedback " +
  "experience comfort management advice instructions instruction template campaign message messages text report reports certificate prescription " +
  "rx referral invoice bill receipt payment paid unpaid due balance advance deposit discount amount total fee fees charges cost estimate quote " +
  "quotation appointment appointments appt booking visit visits session sessions procedure procedures name names surname phone mobile email address " +
  "dob contact whatsapp number numbers rs inr rupees upi cash card cheque online emi male female boy girl man woman child children adult adults " +
  "years year yrs yr months month weeks week days day hours hour mins min minutes years-old old aged urgent important fine ready available " +
  "dental dentist dentistry hospital centre center multispeciality speciality clinics doctors dentists physician surgeon specialist nurse staff " +
  "receptionist assistant admin owner manager team everyone everybody someone anyone family friend friends relative relatives neighbour neighbor " +
  "curo crudoc svayatta gemini claude sarvam google patients pt pts clinical oral maxillofacial orthodontic orthodontics endodontic endodontics " +
  "periodontal periodontics prosthodontic prosthodontics pedodontic pedodontics paediatric pediatric geriatric general " +
  // clinical words
  "pain tooth teeth gum gums caries cavity cavities decay extraction extractions extract root canal rct crown crowns bridge bridges implant implants " +
  "denture dentures scaling polishing filling fillings composite amalgam gic braces aligner aligners ortho endo perio pulp pulpitis abscess swelling " +
  "fever bleeding sensitivity sensitive ulcer infection antibiotic antibiotics painkiller analgesic xray x-ray xrays opg cbct rvg iopa radiograph " +
  "scan mouth jaw lip lips tongue palate molar molars premolar premolars canine incisor incisors wisdom bite occlusion tmj trauma fracture " +
  "fractured broken chipped mobile mobility loose recession plaque calculus tartar halitosis whitening bleaching veneer veneers cleaning " +
  "diabetes diabetic hypertension hypertensive asthma allergy allergic allergies thyroid cardiac heart blood pressure bp sugar medication " +
  "medicines medicine tablet tablets capsule capsules syrup injection amoxicillin paracetamol ibuprofen metronidazole augmentin azithromycin " +
  "clindamycin diclofenac aceclofenac ketorolac chlorhexidine lignocaine lidocaine articaine local anaesthesia anesthesia sedation " +
  "swollen swell painful pus discharge sinus hurt hurts hurting ache aching sore soreness cold hot sweet chewing eating drinking sleeping " +
  "bruxism clenching grinding stain stains discolouration discoloration crowding spacing gap gaps diastema overbite overjet crossbite " +
  "open deep midline mandible maxilla maxillary mandibular upper lower left right front back anterior posterior buccal lingual palatal " +
  "mesial distal occlusal incisal cervical lateral central first second third fourth fifth sixth seventh eighth tab cap syp inj mg ml gm mcg " +
  "bd tds qid od sos hs bid tid prn stat daily twice thrice once after before food meals " +
  // Hinglish / Marathi-in-Latin function words
  "ko ka ki ke se ne hai hain ho tha thi aur ya par pe mein bahut dard bukhar daant dant aaj kal abhi nahi nahin haan ji kya kab kaise aaya aayi " +
  "aaye aana bata batao bol bola boli bulao karo karna karni chahiye mujhe mera meri mere unka unki unko inka hum aap aapka aapki tum uska uski " +
  "usko isko yeh ye woh wo ab phir fir bhi to toh sirf bas lekin magar kyunki isliye kripya krupya plz pls sahab saheb sahib bhai tai taai didi " +
  "bhabhi uncle aunty aunt kaka kaki mama dost bhau sau shrimati kumari kum mast prof er la lo li le cha chi che hota hoti hote ahe aahe aahet " +
  "ala ali ale gela geli gele zala zali zale mala tula tyala tila tyancha tichi tyanchi amhi tumhi tumchya majhya majha majhi nako pahije " +
  "pahijet dukhtay dukhtoy dukhte dukh sujan soojan sujla suj ghya dya dyaa kara kar karun karaa sang sanga saanga bol bolun boluya"
).split(/\s+/).filter(Boolean));

const DEV_STOP = new Set((
  "ला ने को चा ची चे ही च आहे आहेत आहेस है हैं हूँ हूं था थी थे से का की के साठी च्या मध्ये मधे मला मी मैं मुझे हम आम्ही तुम्ही आपण आप आपको आपला आपली आपले " +
  "आपका आपकी तुमचा तुमची तुमचे यांना यांचे यांचा यांची यांच्या यांनी यांचं त्यांना त्याला तिला त्याचे तिचे त्यांचे तो ती ते हे हा या आणि और व तसेच पण परंतु " +
  "लेकिन किंवा कृपया कृपा आज उद्या काल परवा कल आजच सकाळी दुपारी संध्याकाळी रात्री सुबह शाम रात दिवस दिन तारीख वेळ समय वाजता बजे डॉक्टर डॉ साहेब साहब सर मॅडम " +
  "मैडम ताई दादा भाऊ जी पेशंट रुग्ण मरीज दात दाढ दर्द दुखणे दुखत दुखतोय दुखतंय दुखतो दुखते ताप बुखार सूज सूजन रक्त खून उपचार इलाज औषध दवा गोळी तपासणी जांच " +
  "फी शुल्क रुपये रुपए रु बिल पावती अपॉइंटमेंट अपॉईंटमेंट भेट क्लिनिक दवाखाना हॉस्पिटल आई वडील पती पत्नी म्हणाले म्हणतात म्हणते बोले बोला बोली सांगितले कहा कहते " +
  "आले आली आला आया आयी नाव नाम नांव फोन मोबाईल मोबाइल नंबर नं पत्ता पता वय उम्र साल वर्ष वर्षे महिना महीना बुकिंग रिपोर्ट एक्स-रे एक्सरे आणा लावा करा करना करें " +
  "कराल करू नका नको पाहिजे चाहिए चाहिये होता होती होते झाला झाली झाले गेला गेली गेले गया गयी गए नमस्कार नमस्ते धन्यवाद शुक्रिया आभार"
).split(/\s+/).filter(Boolean));

function isStopToken(tok: string): boolean {
  if (/[ऀ-ॿ]/.test(tok)) return DEV_STOP.has(tok);
  return STOP.has(tok.toLowerCase());
}

const MAX_NAMES = 200;
const MAX_NAME_LENGTH = 120;
const MAX_LEARNED_FORMS = 400;

/** The optional `mask` field a caller puts in the body. The gateway strips it. */
export interface MaskInput {
  names?: string[];
  off?: boolean;
}

// ---------------------------------------------------------------------------
// Name cues
// ---------------------------------------------------------------------------
interface NameCue {
  re: RegExp;
  /** Only a capitalised (or Devanagari) word counts as a name. */
  strict: boolean;
  max: number;
}

const HON_END = "(?:\\.[ \\t]*|[ \\t]+)";
const NAME_FIELD =
  `(?:(?:patient|pt|client|customer|person|guardian|parent|full|first|last|child|baby)(?:'s|’s)?[ \\t]+name(?:[ \\t]+is)?[ \\t]*[:=\\-–]?[ \\t]*|` +
  `(?<![\\p{L}\\p{N}][ \\t]{1,3})${LB}name[ \\t]*(?:is[ \\t]+|[:=][ \\t]*)|(?:my[ \\t]+)?name[ \\t]+is[ \\t]+|(?:naam|nav)[ \\t]*[:\\-][ \\t]*)`;
const DEV_NAME_EXCLUDE =
  "(?<!(?:औषधाचे|औषधाचं|औषध|दवा|दवाई|गोळीचे|गोळी|क्लिनिकचे|क्लिनिक|दवाखान्याचे|हॉस्पिटलचे|हॉस्पिटल|टेस्टचे|टेस्ट|चाचणीचे|तपासणीचे|उपचाराचे|उपचार)\\s*(?:का|की|चे|चा|ची|चं)?\\s*)";
const DEV_NAME_FIELD = `(?<![\\p{L}\\p{M}])${DEV_NAME_EXCLUDE}(?:नाव|नाम|नांव)(?:[ \\t]*(?:है|आहे|हे))?[ \\t]*[:=\\-–]?[ \\t]*`;

const NAME_CUES: NameCue[] = [
  // Honorifics: a lowercase name is fine after Mr/Mrs/Dr ("mr ramesh").
  {re: new RegExp(`(?<!\\d[ \\t]?)${LB}(?:mr|mrs|ms|dr|shri|shree|shrimati|smt|prof|kumari)${HON_END}`, "giu"), strict: false, max: 4},
  {re: new RegExp(`${LB}(?:miss|master|baby|doctor)${HON_END}`, "giu"), strict: true, max: 4},
  // Field labels.
  {re: new RegExp(NAME_FIELD, "giu"), strict: false, max: 4},
  // s/o, d/o, w/o, c/o, "wife of" ...
  {re: new RegExp(`${LB}(?:[sdwc]/o|(?:son|daughter|wife|husband|spouse|mother|father|brother|sister|child|baby|ward)[ \\t]+of)${RB}[ \\t]*[:\\-]?[ \\t]*`, "giu"), strict: false, max: 4},
  {re: new RegExp(`${LB}(?:referred|sent|forwarded|referral)[ \\t]+(?:by|from)${RB}[ \\t]*[:\\-]?[ \\t]*|${LB}ref(?:\\.|d)?[ \\t]+by[ \\t]*[:\\-]?[ \\t]*|${LB}referring[ \\t]+(?:dentist|doctor|physician|dr)[ \\t]*[:\\-]?[ \\t]*`, "giu"), strict: true, max: 4},
  // Relations followed by a name ("father Ramesh", "wife: Sunita").
  {re: new RegExp(`${LB}(?:father|mother|husband|wife|brother|sister|spouse|son|daughter|uncle|aunt|grandfather|grandmother|grandson|granddaughter|guardian|friend|neighbou?r|colleague)(?:'s|’s)?(?:[ \\t]+name)?[ \\t]*[:,\\-–]?[ \\t]+`, "giu"), strict: true, max: 4},
  // "Patient Ramesh Kumar", "Pt: Sunita".
  {re: new RegExp(`${LB}(?:patient|pt|client|customer|member|caller)${RB}[ \\t]*[:\\-–]?[ \\t]*`, "giu"), strict: true, max: 4},
  // Calling or messaging someone.
  {re: new RegExp(`${LB}(?:call|phone|ring|contact|whatsapp|msg|message|remind|inform|notify|text|mail|email|meet|welcome)${RB}[ \\t]+(?:back[ \\t]+)?`, "giu"), strict: true, max: 4},
  // Booking and billing phrases: "appointment for Sunita".
  {re: new RegExp(`${LB}(?:book(?:ing|ed)?|appointment|appt|visit|invoice|bill|receipt|prescription|rx|report|certificate|referral|consent|slot|reminder|reschedule|cancel(?:led)?|follow[- ]?up|recall|treatment|plan|estimate|quotation|payment)(?:[ \\t]+[\\p{L}]+){0,2}?[ \\t]+(?:for|of|to|with)[ \\t]+`, "giu"), strict: true, max: 4},
  {re: new RegExp(`${LB}(?:received[ \\t]+from|paid[ \\t]+by|billed[ \\t]+to|bill[ \\t]+to|invoice[ \\t]+to|issued[ \\t]+to|prepared[ \\t]+for|collected[ \\t]+from|payment[ \\t]+(?:from|by))${RB}[ \\t]+`, "giu"), strict: true, max: 4},
  // Greetings and introductions.
  {re: new RegExp(`${LB}(?:hi|hello|hey|dear|namaste|namaskar|good[ \\t]+(?:morning|afternoon|evening)|thank[ \\t]+you|thanks|regards)${RB}[ \\t]*,?[ \\t]*`, "giu"), strict: true, max: 3},
  {re: new RegExp(`${LB}(?:this[ \\t]+is|i[ \\t]+am|i'm|myself|it's)${RB}[ \\t]+`, "giu"), strict: true, max: 3},
  // Devanagari.
  {re: new RegExp(`${LB}(?:श्रीमती|श्रीमान|श्री|सौ|कुमारी|कु|डॉ|बेबी|मास्टर|चि|सुश्री|कै|स्व)${HON_END}`, "gu"), strict: false, max: 4},
  {re: new RegExp(DEV_NAME_FIELD, "gu"), strict: false, max: 4},
  {re: new RegExp(`${LB}(?:वडील|वडिलांचे|पिता|पिताजी|आई|माता|माताजी|पती|पत्नी|यजमान|भाऊ|बहीण|बहन|भाई|मुलगा|मुलगी|बेटा|बेटी)(?:[ \\t]*(?:चे|का|की|चा|ची))?(?:[ \\t]*(?:नाव|नाम))?[ \\t]*[:=\\-–][ \\t]*`, "gu"), strict: false, max: 4},
  {re: new RegExp(`${LB}(?:नमस्कार|नमस्ते|प्रिय|हॅलो|हेलो|हाय)[ \\t]*,?[ \\t]*`, "gu"), strict: false, max: 2},
  {re: new RegExp(`${LB}(?:बुकिंग|अपॉइंटमेंट|अपॉईंटमेंट|अपॉइन्टमेंट|एपॉइंटमेंट|पावती|रिसीट|प्रिस्क्रिप्शन)[ \\t]*(?:साठी|के[ \\t]+लिए|की|का)[ \\t]+`, "gu"), strict: false, max: 3},
];

/** "Ramesh ji", "Sunita tai", "Sharma saheb": a capitalised word before an address suffix. */
const RE_NAME_SUFFIX_LATIN = new RegExp(
  `${LB}(\\p{Lu}[\\p{L}]{1,}(?:[ \\t]+\\p{Lu}[\\p{L}]{1,})?)[ \\t]+(?:ji|saheb|sahab|sahib|bhai|bhau|tai|taai|didi|bhabhi|kaka|kaki|uncle|aunty)${RB}`, "giu");
/** Devanagari words before यांना/यांचे ... or जी/साहेब/ताई. */
const RE_NAME_SUFFIX_DEV = new RegExp(
  "((?:[\\u0900-\\u0963\\u0970-\\u097f]+[ \\t]+){0,2}[\\u0900-\\u0963\\u0970-\\u097f]+)[ \\t]+" +
  "(?:यांना|यांचे|यांचा|यांची|यांच्या|यांनी|यांचं|ह्यांना|जी|साहेब|साहब|ताई|भाऊ)(?![\\p{L}\\p{M}\\p{N}_])", "gu");
/** "मी सुनीता देशमुख बोलतेय" */
const RE_NAME_SPEAKING_DEV = new RegExp(
  `${LB}(?:मी|मैं|मै)[ \\t]+((?:[\\u0900-\\u0963\\u0970-\\u097f]+[ \\t]+){1,3}?)(?=बोलत|बोल[ \\t]+रह)`, "gu");

const LAT_CAP = /^(?:\p{Lu}\.|\p{Lu}[\p{L}]+(?:['’-]\p{L}+)*)/u;
const LAT_LOW = /^\p{Ll}{3,}(?:['’-]\p{L}+)*/u;
const DEV_TOKEN = /^[ऀ-ॣ॰-ॿ]{2,}/;

/** Reads up to `max` name words from `from`. Never crosses a line break or punctuation. */
function readNameTokens(text: string, from: number, strict: boolean, max: number): string[] {
  const toks: string[] = [];
  let pos = from;
  let firstLower = false;
  while (toks.length < max) {
    let p = pos;
    while (p < text.length && (text[p] === " " || text[p] === "\t")) p++;
    if (toks.length > 0 && p === pos) break;
    const rest = text.slice(p, p + 64);
    let tok = "";
    let lower = false;
    const dev = DEV_TOKEN.exec(rest);
    if (dev) {
      tok = dev[0];
    } else {
      const cap = LAT_CAP.exec(rest);
      if (cap) {
        tok = cap[0];
      } else if (!strict && (toks.length === 0 || (toks.length === 1 && firstLower))) {
        const low = LAT_LOW.exec(rest);
        if (low && !/(?:ing|ed|ly)$/i.test(low[0])) {
          tok = low[0];
          lower = true;
        }
      }
    }
    if (!tok) break;
    const possessive = /['’]s$/i.test(tok);
    const bare = possessive ? tok.replace(/['’]s$/i, "") : tok;
    if (bare.length < 1 || isStopToken(bare) || /^\p{Lu}\.$/u.test(bare) && toks.length === 0) break;
    toks.push(bare);
    if (toks.length === 1) firstLower = lower;
    pos = p + tok.length;
    if (possessive) break;
  }
  return toks;
}

function readTokensBackward(words: string[]): string[] {
  const out: string[] = [];
  for (let i = words.length - 1; i >= 0 && out.length < 3; i--) {
    const w = words[i];
    if (isStopToken(w)) break;
    out.unshift(w);
  }
  return out;
}

// ---------------------------------------------------------------------------
// The vault
// ---------------------------------------------------------------------------
const NAME_KEY = /^(?:patient|patient_?name|full_?name|first_?name|last_?name|guardian(?:_?name)?|parent(?:_?name)?|father(?:_?name)?|mother(?:_?name)?|spouse(?:_?name)?|referr\w*|contact_?name|display_?name|customer_?name|client_?name|caller_?name|person_?name)$/i;

/** Per-request in-memory vault. Never logged or persisted. */
export class MaskVault {
  private readonly markerToValue = new Map<string, string>();
  private readonly valueToMarker = new Map<string, string>();
  private readonly counters: Record<MaskKind, number> = Object.fromEntries(MARKER_KINDS.map((k) => [k, 0])) as Record<MaskKind, number>;
  private readonly forms = new Set<string>();
  private learned = 0;
  private compiled: {latin: RegExp | null; dev: RegExp | null} | null = null;

  constructor(names: string[] = []) {
    for (const raw of names.slice(0, MAX_NAMES)) {
      if (typeof raw !== "string") continue;
      const full = raw.trim().replace(/\s+/g, " ").slice(0, MAX_NAME_LENGTH);
      if (full.length >= 2) this.addName(full.split(" "), true);
    }
  }

  /** How many distinct values were masked so far (a count only, never the values). */
  get size(): number {
    return this.markerToValue.size;
  }

  private getOrCreate(kind: MaskKind, rawValue: string): string {
    const key = `${kind}:${rawValue}`;
    const existing = this.valueToMarker.get(key);
    if (existing) return existing;
    this.counters[kind] += 1;
    const marker = `⟦${kind}${this.counters[kind]}⟧`;
    this.valueToMarker.set(key, marker);
    this.markerToValue.set(marker, rawValue);
    return marker;
  }

  /** Remembers a name (the full form and each word) so every later mention is masked. */
  private addName(tokens: string[], supplied = false): void {
    const clean = tokens.map((t) => t.trim()).filter((t) => t.length > 0);
    if (clean.length === 0) return;
    const add = (f: string) => {
      const folded = fold(f.normalize("NFC"));
      if (this.forms.has(folded)) return;
      if (!supplied && this.learned >= MAX_LEARNED_FORMS) return;
      if (!supplied) this.learned++;
      this.forms.add(folded);
      this.compiled = null;
    };
    const full = clean.join(" ");
    if (full.length >= 2) add(full);
    if (clean.length > 1 || supplied) {
      for (const t of clean) if (t.replace(/\./g, "").length >= 3 && !isStopToken(t)) add(t);
    } else if (clean[0].replace(/\./g, "").length >= 3 && !isStopToken(clean[0])) {
      add(clean[0]);
    }
  }

  /** Looks for names by cue and remembers them. Makes no change to the text. */
  learn(text: string): void {
    if (!text || text.length < 3) return;
    const t = fold(text.replace(/⟦/g, "[").replace(/⟧/g, "]"));
    for (const cue of NAME_CUES) {
      for (const m of t.matchAll(cue.re)) {
        const toks = readNameTokens(t, (m.index ?? 0) + m[0].length, cue.strict, cue.max);
        if (toks.length) this.addName(toks);
      }
    }
    for (const m of t.matchAll(RE_NAME_SUFFIX_LATIN)) {
      const words = m[1].split(/[ \t]+/).filter((w) => !isStopToken(w));
      if (words.length) this.addName(words);
    }
    for (const m of t.matchAll(RE_NAME_SUFFIX_DEV)) {
      const toks = readTokensBackward(m[1].split(/[ \t]+/));
      if (toks.length) this.addName(toks);
    }
    for (const m of t.matchAll(RE_NAME_SPEAKING_DEV)) {
      const toks = m[1].trim().split(/[ \t]+/).filter((w) => !isStopToken(w));
      if (toks.length) this.addName(toks);
    }
  }

  /** Masks a whole value that is known to be a person's name (a JSON field called patientName). */
  maskAsName(value: string): string {
    const v = value.trim();
    if (!v || v.length > MAX_NAME_LENGTH || MARKER_RE.test(v)) {
      MARKER_RE.lastIndex = 0;
      return value;
    }
    MARKER_RE.lastIndex = 0;
    this.addName(v.split(/\s+/));
    return this.getOrCreate("P", value);
  }

  /** Masks identifiers and names. */
  mask(text: string): string {
    if (!text) return text;
    // A marker the caller typed could collide with one of ours: defuse it.
    const clean = text.replace(/⟦/g, "[").replace(/⟧/g, "]");
    this.learn(clean);
    return this.maskPlain(clean);
  }

  /** Puts every marker this vault made back. Unknown markers stay as they are. */
  unmask(text: string): string {
    if (!text || this.markerToValue.size === 0) return text;
    return text.replace(MARKER_RE, (m) => this.markerToValue.get(m) ?? m);
  }

  private nameRegexes(): {latin: RegExp | null; dev: RegExp | null} {
    if (this.compiled) return this.compiled;
    const latin: string[] = [];
    const dev: string[] = [];
    const sorted = Array.from(this.forms).sort((a, b) => b.length - a.length);
    for (const f of sorted) {
      const src = f.split(/\s+/).map(escapeRegex).join("[\\s.\\-_]+");
      (/[ऀ-ॿ]/.test(f) ? dev : latin).push(src);
    }
    this.compiled = {
      latin: latin.length ? new RegExp(`${LB}(?:${latin.join("|")})${RB}`, "giu") : null,
      dev: dev.length ? new RegExp(`${LB}(?:${dev.join("|")})`, "giu") : null,
    };
    return this.compiled;
  }

  private maskPlain(text: string): string {
    let out = text;
    const url = (u: string) => /[?#]/.test(u) || /\d{6,}/.test(u) || /[A-Za-z0-9_-]{20,}/.test(u) ||
      /patient|uhid|mrn|phone|mobile|email|abha|aadhaar|aadhar|invite|token|maps|geo|whatsapp|wa\.me|wa\.link/i.test(u);
    out = this.sub(out, RE_URL, "URL", (_m, orig) => url(orig));
    out = this.sub(out, RE_ABHA_NUM, "ABHA");
    out = this.sub(out, RE_AADHAAR_CUED, "AADHAAR");
    out = this.sub(out, RE_AADHAAR, "AADHAAR");
    out = this.sub(out, RE_ABHA_ADDR, "ABHA_ADDR");
    out = this.sub(out, RE_EMAIL, "EMAIL");
    out = this.sub(out, RE_PHONE, "PHONE");
    out = this.sub(out, RE_PHONE_CUED, "PHONE", (_m, orig) => {
      const digits = orig.replace(/\D/g, "").length;
      return digits >= 7 && digits <= 13 && !/^\d{1,2}[/-]\d{1,2}[/-]\d{2,4}$/.test(orig.trim());
    });
    out = this.sub(out, RE_PAN, "PAN");
    out = this.sub(out, RE_PAN_CUED, "PAN");
    out = this.sub(out, RE_PASSPORT, "GOVID");
    out = this.sub(out, RE_DL, "GOVID");
    out = this.sub(out, RE_VOTER, "GOVID");
    out = this.sub(out, RE_VOTER_PLAIN, "GOVID");
    out = this.sub(out, RE_PLATE_CUED, "GOVID");
    out = this.sub(out, RE_PLATE, "GOVID");
    out = this.sub(out, RE_ID_CUED, "ID");
    out = this.sub(out, RE_DOB, "DOB");
    out = this.sub(out, RE_GPS_PAIR, "GPS", (_m, orig) => {
      const nums = orig.match(/-?\d{1,3}\.\d+/g) ?? [];
      return nums.length === 2 && Math.abs(parseFloat(nums[0])) <= 90 && Math.abs(parseFloat(nums[1])) <= 180;
    });
    out = this.sub(out, RE_GPS_CUED, "GPS");
    out = this.sub(out, RE_GPS_DMS, "GPS");
    out = this.subSpans(out, findAddressSpans, "ADDR");
    out = this.sub(out, RE_PIN_CUED, "PIN");
    out = this.sub(out, RE_PIN_CITY, "PIN");
    const {latin, dev} = this.nameRegexes();
    if (latin) out = this.sub(out, latin, "P");
    if (dev) out = this.sub(out, dev, "P");
    return out;
  }

  /** Replaces matches of `pattern` (found on the folded text) outside existing markers. */
  private sub(text: string, pattern: RegExp, kind: MaskKind,
    accept?: (m: RegExpMatchArray, original: string) => boolean): string {
    return this.subSpans(text, (folded) => {
      const spans: Span[] = [];
      for (const m of folded.matchAll(pattern)) {
        const start = m.index ?? 0;
        if (m[0].length === 0) continue;
        if (accept && !accept(m, m[0])) continue;
        spans.push({start, end: start + m[0].length});
      }
      return spans;
    }, kind);
  }

  private subSpans(text: string, find: (folded: string) => Span[], kind: MaskKind): string {
    const out: string[] = [];
    let pos = 0;
    const markers = new RegExp(MARKER_RE.source, "g");
    const run = (seg: string): string => {
      if (!seg) return seg;
      const spans = find(fold(seg));
      if (spans.length === 0) return seg;
      let res = "";
      let last = 0;
      for (const s of spans) {
        if (s.start < last) continue;
        res += seg.slice(last, s.start) + this.getOrCreate(kind, seg.slice(s.start, s.end));
        last = s.end;
      }
      return res + seg.slice(last);
    };
    let m: RegExpExecArray | null;
    while ((m = markers.exec(text)) !== null) {
      if (m.index > pos) out.push(run(text.slice(pos, m.index)));
      out.push(m[0]);
      pos = m.index + m[0].length;
    }
    if (pos < text.length) out.push(run(text.slice(pos)));
    return out.join("");
  }
}

interface Span {
  start: number;
  end: number;
}

/** Postal addresses: after an address cue up to the PIN or the end of the sentence, and a PIN near address words. */
function findAddressSpans(t: string): Span[] {
  const spans: Span[] = [];
  const taken = (i: number) => spans.some((s) => i >= s.start && i < s.end);
  for (const m of t.matchAll(ADDRESS_CUE)) {
    const start = (m.index ?? 0) + m[0].length;
    if (taken(start)) continue;
    let end = start;
    const limit = Math.min(t.length, start + 200);
    let sawPin = false;
    while (end < limit) {
      const ch = t[end];
      if (ch === "\n") break;
      if (/[.;!?]/.test(ch) && /\s|$/.test(t[end + 1] ?? " ")) {
        const word = /([A-Za-z]+)$/.exec(t.slice(Math.max(0, end - 8), end))?.[1]?.toLowerCase() ?? "";
        const after = t.slice(end + 1).trimStart();
        if (!ABBREV_BEFORE_DOT.has(word) && (after === "" || /^[\p{Lu}ऀ-ॿ]/u.test(after)) && end - start >= 3) break;
      }
      const pin = /^[1-9]\d{2}\s?\d{3}(?!\d)/.exec(t.slice(end));
      if (pin && !/\d/.test(t[end - 1] ?? " ")) {
        end += pin[0].length;
        sawPin = true;
        break;
      }
      end++;
    }
    while (end > start && /[\s,;]/.test(t[end - 1])) end--;
    if (!sawPin && end - start < 3) continue;
    if (end - start >= 3) spans.push({start, end});
  }
  // A PIN near address words, with no "Address:" in front.
  for (const m of t.matchAll(RE_PIN_ANY)) {
    const pinStart = m.index ?? 0;
    if (taken(pinStart) || /[₹$]|rs\.?\s*$|inr\s*$/i.test(t.slice(Math.max(0, pinStart - 4), pinStart))) continue;
    let lineStart = t.lastIndexOf("\n", pinStart) + 1;
    lineStart = Math.max(lineStart, pinStart - 120);
    const window = t.slice(lineStart, pinStart);
    let earliest = -1;
    for (const w of window.matchAll(ADDRESS_WORDS)) {
      earliest = (w.index ?? 0);
      break;
    }
    if (earliest < 0) continue;
    // Walk back over a house number or building name just before the first address word.
    let s = lineStart + earliest;
    for (let i = 0; i < 3; i++) {
      const before = t.slice(lineStart, s).replace(/[ \t,]+$/, "");
      const prev = /([^\s,]+)$/.exec(before)?.[1] ?? "";
      if (!prev || isStopToken(prev) || !(/\d/.test(prev) || /^\p{Lu}/u.test(prev)) || /[.!?;:]$/.test(prev)) break;
      s = lineStart + before.length - prev.length;
    }
    spans.push({start: s, end: pinStart + m[0].length});
  }
  spans.sort((a, b) => a.start - b.start);
  // Merge overlaps.
  const merged: Span[] = [];
  for (const s of spans) {
    const last = merged[merged.length - 1];
    if (last && s.start <= last.end) last.end = Math.max(last.end, s.end);
    else merged.push({...s});
  }
  return merged;
}

/**
 * Unmasks a stream: holds back a trailing partial marker (`⟦` without `⟧`)
 * and joins it to the next chunk, so a marker split across chunks restores.
 */
export class StreamUnmasker {
  private carry = "";

  constructor(private readonly vault: MaskVault) {}

  push(chunk: string): string {
    if (!chunk && !this.carry) return "";
    const buf = this.carry + chunk;
    this.carry = "";
    const lastOpen = buf.lastIndexOf("⟦");
    if (lastOpen !== -1 && buf.indexOf("⟧", lastOpen) === -1) {
      const tail = buf.slice(lastOpen);
      if (tail.length <= 24 && /^⟦[A-Z0-9_]*$/.test(tail)) {
        this.carry = tail;
        return this.vault.unmask(buf.slice(0, lastOpen));
      }
    }
    return this.vault.unmask(buf);
  }

  flush(): string {
    if (!this.carry) return "";
    const rest = this.vault.unmask(this.carry);
    this.carry = "";
    return rest;
  }
}

/**
 * Whether to mask this request, and which names to hide.
 *
 *  - Off everywhere when the global switch is off.
 *  - `mask.off: true` is honoured only for service callers.
 *  - `maskOption` is the body's `mask` field; pass undefined where the caller can't send one.
 */
export function shouldMask(
  globalMaskingEnabled: boolean,
  callerKind: CallerKind | undefined,
  maskOption: unknown,
): {enabled: boolean; names: string[]} {
  if (!globalMaskingEnabled) return {enabled: false, names: []};
  const m = maskOption && typeof maskOption === "object" && !Array.isArray(maskOption) ?
    (maskOption as MaskInput) : undefined;
  if (callerKind === "service" && m?.off === true) return {enabled: false, names: []};
  const names = Array.isArray(m?.names) ? m.names.filter((x): x is string => typeof x === "string") : [];
  return {enabled: true, names};
}

// ---------------------------------------------------------------------------
// Gemini bodies
// ---------------------------------------------------------------------------

/**
 * Masks the text parts of `contents` and `systemInstruction`, and the strings
 * inside function-call arguments and function responses. Pictures and audio
 * (inlineData, fileData) can't be masked and are left as they are.
 */
export function maskGeminiBody(body: Record<string, unknown>, vault: MaskVault): Record<string, unknown> {
  const learnText = (s: string) => {
    vault.learn(s);
    return s;
  };
  const learnJson = (v: unknown) => walkJson(v, undefined, (s, key) => {
    if (key && NAME_KEY.test(key)) vault.maskAsName(s);
    else vault.learn(s);
    return s;
  });
  const contents = Array.isArray(body.contents) ? body.contents : undefined;
  // First learn every name in the request, so a name given in one part is hidden in all parts.
  contents?.forEach((c) => mapContent(c, learnText, learnJson));
  if (body.systemInstruction !== undefined) mapContent(body.systemInstruction, learnText, learnJson);

  const maskText = (s: string) => vault.mask(s);
  const maskJson = (v: unknown) => walkJson(v, undefined, (s, key) =>
    key && NAME_KEY.test(key) ? vault.maskAsName(s) : vault.mask(s));
  const out: Record<string, unknown> = {...body};
  if (contents) out.contents = contents.map((c) => mapContent(c, maskText, maskJson));
  if (out.systemInstruction !== undefined) out.systemInstruction = mapContent(out.systemInstruction, maskText, maskJson);
  return out;
}

function mapContent(node: unknown, onText: (s: string) => string, onJson: (v: unknown) => unknown): unknown {
  if (typeof node === "string") return onText(node);
  if (!node || typeof node !== "object" || Array.isArray(node)) return node;
  const obj = node as Record<string, unknown>;
  const out: Record<string, unknown> = {...obj};
  if (Array.isArray(obj.parts)) {
    out.parts = obj.parts.map((p) => {
      if (!p || typeof p !== "object") return p;
      const part = p as Record<string, unknown>;
      const next: Record<string, unknown> = {...part};
      if (typeof part.text === "string") next.text = onText(part.text);
      const fc = part.functionCall;
      if (fc && typeof fc === "object" && !Array.isArray(fc)) {
        next.functionCall = {...(fc as Record<string, unknown>), args: onJson((fc as Record<string, unknown>).args)};
      }
      const fr = part.functionResponse;
      if (fr && typeof fr === "object" && !Array.isArray(fr)) {
        next.functionResponse = {...(fr as Record<string, unknown>), response: onJson((fr as Record<string, unknown>).response)};
      }
      return next;
    });
  }
  return out;
}

function walkJson(v: unknown, key: string | undefined, f: (s: string, key?: string) => string): unknown {
  if (typeof v === "string") return f(v, key);
  if (Array.isArray(v)) return v.map((x) => walkJson(x, key, f));
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [k, walkJson(x, k, f)]));
  }
  return v;
}

/** True when contents carry pictures, audio or files (inlineData / fileData), which can't be masked. */
export function hasUnmaskableMedia(body: Record<string, unknown>): boolean {
  const contents = body.contents;
  if (!Array.isArray(contents)) return false;
  return contents.some((c) => {
    const parts = (c as {parts?: unknown})?.parts;
    return Array.isArray(parts) && parts.some((p) => p && typeof p === "object" &&
      ((p as Record<string, unknown>).inlineData !== undefined || (p as Record<string, unknown>).fileData !== undefined ||
        (p as Record<string, unknown>).inline_data !== undefined || (p as Record<string, unknown>).file_data !== undefined));
  });
}

/** Restores identifiers in every string of the candidates' parts (text and function-call arguments). */
export function unmaskGeminiReply(reply: unknown, vault: MaskVault): unknown {
  if (!reply || typeof reply !== "object" || Array.isArray(reply)) return reply;
  const obj = reply as Record<string, unknown>;
  if (!Array.isArray(obj.candidates)) return reply;
  return {
    ...obj,
    candidates: obj.candidates.map((cand) => {
      if (!cand || typeof cand !== "object") return cand;
      const c = cand as Record<string, unknown>;
      const content = c.content as Record<string, unknown> | undefined;
      if (!content || typeof content !== "object" || !Array.isArray(content.parts)) return cand;
      return {...c, content: {...content, parts: content.parts.map((p) => deepUnmask(p, vault))}};
    }),
  };
}

function deepUnmask(v: unknown, vault: MaskVault): unknown {
  if (typeof v === "string") return vault.unmask(v);
  if (Array.isArray(v)) return v.map((x) => deepUnmask(x, vault));
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [k, deepUnmask(x, vault)]));
  }
  return v;
}

// ---------------------------------------------------------------------------
// Sarvam translate
// ---------------------------------------------------------------------------

/**
 * For the Sarvam translate relay: masks `input` in a JSON body. Returns the
 * new body, or null if the body isn't a JSON object with a text `input` (then
 * it goes on unchanged). `mask` is removed.
 */
export function maskTranslateBody(raw: Buffer, vault: MaskVault): Buffer | null {
  try {
    const body = JSON.parse(raw.toString("utf8")) as Record<string, unknown>;
    if (!body || typeof body !== "object" || typeof body.input !== "string") return null;
    const {mask: _mask, ...rest} = body;
    return Buffer.from(JSON.stringify({...rest, input: vault.mask(body.input)}));
  } catch {
    return null;
  }
}

/** Reads the `mask` option from a JSON relay body without changing it. */
export function maskOptionOf(raw: Buffer): unknown {
  try {
    return (JSON.parse(raw.toString("utf8")) as {mask?: unknown}).mask;
  } catch {
    return undefined;
  }
}

/** Restores identifiers in a Sarvam translate reply. */
export function unmaskTranslateReply(raw: Buffer, vault: MaskVault): Buffer {
  try {
    const body = JSON.parse(raw.toString("utf8")) as Record<string, unknown>;
    if (!body || typeof body.translated_text !== "string") return raw;
    return Buffer.from(JSON.stringify({...body, translated_text: vault.unmask(body.translated_text)}));
  } catch {
    return raw;
  }
}

// ---------------------------------------------------------------------------
// Residual check: the last gate before the vendor
// ---------------------------------------------------------------------------
const R_PHONE = /(?<!\d)(?:(?:\+|00)[ ]?91[ .-]?|91[ .-]?(?=[6-9])|0)?[6-9]\d{4}[ .-]?\d{5}(?!\d)/;
const R_EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/;
const R_AADHAAR = /(?<!\d)\d{4}[ -]?\d{4}[ -]?\d{4}(?!\d)/;
const R_ABHA = /(?<!\d)\d{2}[ -]?\d{4}[ -]?\d{4}[ -]?\d{4}(?!\d)/;
const R_PAN = /(?<![A-Z0-9])[A-Z]{5}\d{4}[A-Z](?![A-Z0-9])/;
const R_NAME_LINE = new RegExp(
  `(?:^|\\n)[ \\t]*(?:(?:patient|pt)(?:'s|’s)?[ \\t]+)?name[ \\t]*[:=][ \\t]*(\\p{Lu}[\\p{L}]+|[\\u0900-\\u0963\\u0970-\\u097f]{2,})`, "iu");
const R_NAME_LINE_DEV = new RegExp(
  `(?:^|\\n)[ \\t]*(?:नाव|नाम|नांव)[ \\t]*[:=][ \\t]*([\\u0900-\\u0963\\u0970-\\u097f]{2,})`, "u");

/** The kinds of personal data still visible in `text` (never the values). Markers are ignored. */
export function findResidualPersonalData(text: string): string[] {
  if (!text) return [];
  const kinds = new Set<string>();
  for (const seg of text.split(MARKER_RE)) {
    if (!seg) continue;
    const f = fold(seg);
    if (R_PHONE.test(f)) kinds.add("phone");
    if (R_EMAIL.test(f)) kinds.add("email");
    if (R_ABHA.test(f)) kinds.add("abha");
    else if (R_AADHAAR.test(f)) kinds.add("aadhaar");
    if (R_PAN.test(f)) kinds.add("pan");
    for (const re of [R_NAME_LINE, R_NAME_LINE_DEV]) {
      const m = re.exec(seg);
      if (m && !isStopToken(m[1])) kinds.add("name");
    }
  }
  return Array.from(kinds);
}

const SKIP_SCAN_KEYS = new Set(["inlineData", "inline_data", "fileData", "file_data", "thoughtSignature", "thought_signature", "mimeType", "mime_type"]);

function scanStrings(v: unknown, key: string | undefined, kinds: Set<string>): void {
  if (typeof v === "string") {
    if (v.length >= 200 && /^[A-Za-z0-9+/=_-]+$/.test(v)) return; // an opaque blob, not text
    for (const k of findResidualPersonalData(v)) kinds.add(k);
    if (key && NAME_KEY.test(key) && v.replace(MARKER_RE, "").replace(/[^\p{L}]/gu, "").length > 0) kinds.add("name");
    return;
  }
  if (Array.isArray(v)) {
    for (const x of v) scanStrings(x, key, kinds);
    return;
  }
  if (v && typeof v === "object") {
    for (const [k, x] of Object.entries(v as Record<string, unknown>)) {
      if (!SKIP_SCAN_KEYS.has(k)) scanStrings(x, k, kinds);
    }
  }
}

/** Scans everything in contents and systemInstruction that goes to Gemini, after masking. */
export function findResidualInGeminiBody(body: Record<string, unknown>): string[] {
  const kinds = new Set<string>();
  scanStrings(body.contents, undefined, kinds);
  scanStrings(body.systemInstruction, undefined, kinds);
  return Array.from(kinds);
}

/** Scans the `input` of a masked Sarvam translate body. */
export function findResidualInTranslateBody(raw: Buffer): string[] {
  try {
    const body = JSON.parse(raw.toString("utf8")) as {input?: unknown};
    return typeof body.input === "string" ? findResidualPersonalData(body.input) : [];
  } catch {
    return [];
  }
}

/** The 422 for a request that still carries personal data after masking. Lists kinds, never values. */
export function unmaskedPersonalData(kinds: string[]): GatewayError {
  return new GatewayError(422, "unmasked_personal_data",
    `The text still contains personal data (${kinds.join(", ")}) that could not be hidden, so it was not sent. ` +
    "Remove it or pass it as a masked placeholder.");
}

/** Throws unmasked_personal_data if any residual kind was found. */
export function assertNoResidual(kinds: string[]): void {
  if (kinds.length > 0) throw unmaskedPersonalData(kinds);
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}
