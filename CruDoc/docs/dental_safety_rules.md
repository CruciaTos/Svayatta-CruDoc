# Dental safety rules to review

These are all the fixed rules the app will use to warn before a procedure and beside a prescription. **No dentist has checked them yet, and nothing in the app shows them.** A dentist must go through this page, change what is wrong and sign it first.

This page is made from the code. Do not edit it: note what is wrong, and the rule is changed in the app.

Rules code: **1011CEED**. It changes when any rule changes, and a signature counts only for the code it was given to.

## How it works

- The app compares the medical history with the planned procedure and shows what to settle first. The dentist decides.
- It never says "safe". With nothing to show it says "Nothing noted". A blank is shown as "Medicines not asked yet", never as "none".
- A medicine name it does not know is shown as "Not recognised, please check".
- A misspelt name is read as the closest one with a rule, and the line says so. A misspelt name never hides a warning.
- A procedure it does not know gets every check.

## 1. Before a procedure

"Plan" is from the plan of 26 December 2026. "Added" came up while building and was not in that plan. The sources are at the end.

| No. | Found | Procedure | When | What the app says | From | Source |
|---|---|---|---|---|---|---|
| 1 | Warfarin or acenocoumarol | It bleeds | Before starting | Check a recent INR: from the last 24 hours, or 72 hours if it has been steady. At 4 or above, delay or refer. Do not stop the medicine without the prescribing doctor. | Plan | S1 |
| 2 | Newer blood thinner | Surgery or a larger wound | Before starting | Bleeding risk. Agree the timing of the dose with the prescribing doctor, treat early in the day, and plan local measures. INR is not a suitable test. | Plan | S1 |
| 3 | Newer blood thinner | It bleeds (not: surgery or a larger wound) | Take care | Bleeding risk. Treat early in the day and plan local measures. INR is not a suitable test. Do not stop the medicine without the prescribing doctor. | Plan | S1 |
| 4 | Blood thinner by injection | It bleeds | Before starting | Ask the dose and what it is for. On a treatment dose, or if unsure, speak to the prescribing doctor first. | Added | S1 |
| 5 | Aspirin, clopidogrel or similar | It bleeds | Take care | Expect longer bleeding and plan local measures. Do not stop the medicine without the prescribing doctor. | Plan | S1 |
| 6 | Blood thinner, name not given | It bleeds | Before starting | Ask which blood thinner it is, or see the strip. The advice differs for each kind. | Added | S1 |
| 7 | More than one kind of blood thinner | It bleeds | Before starting | More than one kind of blood thinner. Speak to the prescribing doctor about the bleeding risk first. | Added | S1 |
| 8 | Medicine linked to jaw bone not healing | It opens the jaw bone | Before starting | Risk of the jaw bone not healing. Ask which medicine, for how long, whether it was for cancer, and about steroids. Past use counts: at any time for tablets and yearly drips, in the last 9 months for denosumab. | Plan | S2 |
| 9 | Radiotherapy to the head or neck | It opens the jaw bone | Before starting | If it was to the head or neck, the bone may not heal. Get specialist advice first. | Plan | None |
| 10 | Cancer | It opens the jaw bone | Before starting | Ask about radiotherapy to the head or neck, bone-strengthening injections, and recent chemotherapy. | Added | S2 |
| 11 | Osteoporosis | It opens the jaw bone | Take care | No bone medicine is listed. Ask about tablets for bones, and about six-monthly or yearly injections. | Added | S2 |
| 12 | Diabetes | Surgery or a larger wound; It opens the jaw bone | Take care | Ask about recent sugar control. | Plan | None |
| 13 | Artificial heart valve or past heart infection | It moves the gum or reaches the root tip | Before starting | Check whether antibiotic cover is needed. | Plan | S3 |
| 14 | Pregnancy | It bleeds; Local anaesthetic; X-ray | Before starting | Ask how many weeks. Check X-rays and medicines against it. | Plan | None |
| 15 | Bleeding disorder | It bleeds | Before starting | Speak to the doctor who treats it before starting. | Added | S1 |
| 16 | Kidney disease | It bleeds | Take care | Can bleed longer. Ask about dialysis, and check doses. | Added | S1 |
| 17 | Liver disease or hepatitis | It bleeds | Take care | Can bleed longer if the liver is affected. Ask about recent blood tests. | Added | S1 |
| 18 | Heart disease | It bleeds | Take care | No blood thinner is listed. Ask whether they take one. | Added | None |
| 19 | Stroke | It bleeds | Take care | No blood thinner is listed. Ask whether they take one. | Added | None |
| 20 | Allergy: Local anaesthetic | Local anaesthetic | Before starting | This procedure needs local anaesthetic. Find out what the reaction was before giving any. | Plan | None |
| 21 | Allergy: Latex | Every procedure | Before starting | Use latex-free gloves and dam. | Plan | None |

With an artificial valve and a penicillin allergy, rule 13 adds: "They are allergic to penicillin, so not amoxicillin."

### What each procedure counts as

| Procedure | Counts as |
|---|---|
| Dental Consultation | Nothing |
| Scaling & Polishing (Full Mouth) | It moves the gum or reaches the root tip |
| Deep Cleaning (Scaling & Root Planing) | It bleeds; It moves the gum or reaches the root tip; Local anaesthetic |
| Composite Restoration | Local anaesthetic |
| Root Canal Treatment | It moves the gum or reaches the root tip; Local anaesthetic; X-ray |
| Porcelain Fused to Metal (PFM) Crown | Local anaesthetic |
| Simple Tooth Extraction | It bleeds; It opens the jaw bone; It moves the gum or reaches the root tip; Local anaesthetic |
| Surgical / Disimpaction Extraction | It bleeds; Surgery or a larger wound; It opens the jaw bone; It moves the gum or reaches the root tip; Local anaesthetic |
| Single Dental Implant | It bleeds; Surgery or a larger wound; It opens the jaw bone; It moves the gum or reaches the root tip; Local anaesthetic |
| Implant crown | Local anaesthetic |
| Gum Graft | It bleeds; Surgery or a larger wound; It moves the gum or reaches the root tip; Local anaesthetic |
| Gum Flap Surgery | It bleeds; Surgery or a larger wound; It opens the jaw bone; It moves the gum or reaches the root tip; Local anaesthetic |
| Biopsy | It bleeds; Surgery or a larger wound; It moves the gum or reaches the root tip; Local anaesthetic |
| Incision and drainage | It bleeds; It moves the gum or reaches the root tip; Local anaesthetic |
| Intraoral Periapical X-Ray (IOPA) | X-ray |
| Panoramic Radiograph (OPG) | X-ray |
| Braces (Upper & Lower) | Nothing |
| Clear Aligners (Upper & Lower) | Nothing |

Extraction of more than 3 teeth at once counts as surgery.

## 2. When writing a prescription

| No. | Patient takes | Prescribed | When | What the app says | From | Source |
|---|---|---|---|---|---|---|
| 22 | Warfarin or acenocoumarol; Blood thinner, name not given | Metronidazole family | Before starting | Makes warfarin much stronger. Choose another medicine, or arrange an INR check with the prescribing doctor. | Plan | S1 |
| 23 | Warfarin or acenocoumarol; Blood thinner, name not given | Miconazole or fluconazole | Before starting | Makes warfarin much stronger, even as a mouth gel. Choose another medicine. | Added | S1 |
| 24 | Warfarin or acenocoumarol; Blood thinner, name not given | Penicillin; Macrolide antibiotic; Clindamycin; Tetracycline | Take care | INR can rise. Tell the patient, and tell whoever checks their INR. | Added | S1 |
| 25 | Warfarin or acenocoumarol; Newer blood thinner; Blood thinner by injection; Blood thinner, name not given; Aspirin, clopidogrel or similar | Ibuprofen-type painkiller | Before starting | Raises the bleeding risk. Paracetamol is the usual first choice. | Plan | S1 |
| 26 | Newer blood thinner | Macrolide antibiotic | Take care | Can raise the bleeding risk. Choose another antibiotic if one suits. | Added | S1 |
| 27 | warfarin; acenocoumarol; phenindione; apixaban; rivaroxaban; dabigatran; edoxaban; ticagrelor | Carbamazepine | Before starting | Can make the blood thinner too weak. Speak to the prescribing doctor first. | Added | S1 |
| 28 | clopidogrel | omeprazole; fluconazole; erythromycin | Before starting | Can make clopidogrel too weak. Choose another medicine. | Added | S1 |
| 29 | ticagrelor | clarithromycin; azithromycin | Before starting | Can make ticagrelor stronger. Choose another antibiotic. | Added | S1 |
| 30 | Allergic to the medicine or its family | That medicine or family | Before starting | Do not give it. Choose a medicine from another family. | Plan | None |
| 31 | Allergic to penicillin | Cephalosporin | Before starting | Not after a severe or quick reaction to penicillin, such as swelling, hives or trouble breathing. Ask what happened. | Added | S3 |
| 32 | Pregnancy | Any medicine | Before starting | Check that each medicine suits the weeks of pregnancy. | Plan | None |

## 3. Medicine names

A missing brand means a missing warning. Please add the brands you see in your clinic. "Not checked" brands were written from general knowledge and nobody has looked them up.

| Medicine | Group | Brands seen on a medicine listing | Brands not checked |
|---|---|---|---|
| warfarin | Warfarin or acenocoumarol | Warf, Sofarin, Uniwarfin |  |
| acenocoumarol | Warfarin or acenocoumarol | Acitrom | Sintrom, Sinthrome, Acenomac |
| phenindione | Warfarin or acenocoumarol |  | Dindevan |
| apixaban | Newer blood thinner | Eliquis, Apigat, Apivas, Apiban, Pixaflo, Zuvixa, Xapilis, Apxaban, Apiquis, Faxapix, Apixapil, Apixabid, Prepixa, Cadiquis, Apigy, Abaxis, Paxiba, Emboxan, Thromboxan |  |
| rivaroxaban | Newer blood thinner | Xarelto, Rivared, Rivaban, Rivaflo, Rovor, Rivarox, Ricosprin |  |
| dabigatran | Newer blood thinner | Pradaxa, Dabigat, Dabigo, Dabipla | Dabistar |
| edoxaban | Newer blood thinner |  | Lixiana, Savaysa |
| heparin | Blood thinner by injection |  |  |
| enoxaparin | Blood thinner by injection | Clexane | Lonopin, Lmwx, Enoxarin |
| dalteparin | Blood thinner by injection |  | Fragmin, Daltepin |
| tinzaparin | Blood thinner by injection |  | Innohep |
| fondaparinux | Blood thinner by injection |  | Arixtra, Fondared |
| aspirin | Aspirin, clopidogrel or similar; Ibuprofen-type painkiller | Ecosprin | Disprin, Loprin, Delisprin, Aspicot, Colsprin |
| clopidogrel | Aspirin, clopidogrel or similar | Aclotil, Adplatt, Antiban, Aptogrel, Asogrel, Carpigrel, Cenoza, Ceruvin, Cidogrel, Clodrel, Clofre, Clolyse, Clopcare, Clopid, Clopigrel, Clopilet, Clopione, Clopitab, Clopitec, Cloplat, Cloprez, Copil, Cugrel, Deplatt, Grelet, Noklot, Noplaq, Nugrel, Orawis, Pidgrel, Plagerine, Plagril, Platloc, Platfree, Platfrin, Psygrel, Stromix, Thinrin, Torplatt, Torpido, Zeter | Plavix, Clavix, Clopivas |
| prasugrel | Aspirin, clopidogrel or similar | Prax, Prasita, Prasudoc, Prasuvas | Efient |
| ticagrelor | Aspirin, clopidogrel or similar | Brilinta, Axcer, Ticaspan, Ticamar, Ticaboom, Ticus, Ticasure, Ticagat, Tikaglor, Ticasave, Ticavic, Ticatime |  |
| dipyridamole | Aspirin, clopidogrel or similar |  | Persantin |
| cilostazol | Aspirin, clopidogrel or similar |  | Pletoz, Cilodoc |
| ticlopidine | Aspirin, clopidogrel or similar |  |  |
| a blood thinner | Blood thinner, name not given |  |  |
| alendronate | Medicine linked to jaw bone not healing | Osteofos, Alensol, Alendrate, Zophost, Ralenost, Denfos, Bifosa, Restofos, Alendix | Fosamax |
| risedronate | Medicine linked to jaw bone not healing | Risofos, Gemfos | Actonel |
| ibandronate | Medicine linked to jaw bone not healing | Idrofos, Bandrone, Bonvid, Aldrosis, Gemidro, Idromet | Bonviva, Boniva |
| zoledronic acid | Medicine linked to jaw bone not healing | Zoldonat, Zolprosis, Zoltero, Natzold, Gemdronic | Aclasta, Zometa, Reclast |
| pamidronate | Medicine linked to jaw bone not healing |  |  |
| etidronate | Medicine linked to jaw bone not healing |  |  |
| clodronate | Medicine linked to jaw bone not healing |  |  |
| denosumab | Medicine linked to jaw bone not healing | Prolia, Xgeva, Denoci, Olimab, Denuril, Denoclast, Denaxa, Denu |  |
| romosozumab | Medicine linked to jaw bone not healing |  | Evenity |
| bevacizumab | Medicine linked to jaw bone not healing |  | Avastin |
| sunitinib | Medicine linked to jaw bone not healing |  | Sutent |
| aflibercept | Medicine linked to jaw bone not healing |  | Zaltrap |
| a medicine for bones | Medicine linked to jaw bone not healing |  |  |
| ibuprofen | Ibuprofen-type painkiller |  | Brufen, Ibugesic, Combiflam, Advil |
| diclofenac | Ibuprofen-type painkiller |  | Voveran, Voltaren, Diclomol, Reactin, Enzoflam |
| aceclofenac | Ibuprofen-type painkiller |  | Zerodol, Hifenac, Aceclo, Dolowin |
| ketorolac | Ibuprofen-type painkiller |  | Ketorol, Toradol, Ketanov |
| nimesulide | Ibuprofen-type painkiller |  | Nise, Nimulid, Nicip |
| naproxen | Ibuprofen-type painkiller |  | Naprosyn, Naxdom |
| mefenamic acid | Ibuprofen-type painkiller |  | Meftal, Ponstan |
| etoricoxib | Ibuprofen-type painkiller |  | Nucoxia, Etoshine, Arcoxia |
| piroxicam | Ibuprofen-type painkiller |  | Dolonex |
| indomethacin | Ibuprofen-type painkiller |  | Indocap |
| ketoprofen | Ibuprofen-type painkiller |  |  |
| dexketoprofen | Ibuprofen-type painkiller |  |  |
| lornoxicam | Ibuprofen-type painkiller |  |  |
| meloxicam | Ibuprofen-type painkiller |  |  |
| celecoxib | Ibuprofen-type painkiller |  |  |
| a painkiller | Ibuprofen-type painkiller |  |  |
| amoxicillin | Penicillin |  | Mox, Novamox, Amoxil, Wymox |
| co-amoxiclav | Penicillin |  | Augmentin, Clavam, Moxikind, Moxclav, Advent |
| ampicillin | Penicillin |  | Ampiclox, Megapen |
| cloxacillin | Penicillin |  |  |
| piperacillin | Penicillin |  |  |
| penicillin | Penicillin |  | Pentids, Penidure |
| cephalexin | Cephalosporin |  | Sporidex |
| cefadroxil | Cephalosporin |  | Droxyl, Odoxil |
| cefixime | Cephalosporin |  | Taxim, Zifi, Mahacef |
| cefuroxime | Cephalosporin |  | Ceftum |
| cefpodoxime | Cephalosporin |  | Cepodem, Monocef |
| ceftriaxone | Cephalosporin |  |  |
| cefazolin | Cephalosporin |  |  |
| cephalosporin | Cephalosporin |  |  |
| metronidazole | Metronidazole family |  | Flagyl, Metrogyl, Metrogyl DG |
| ornidazole | Metronidazole family |  | Ornida, Dazolic |
| tinidazole | Metronidazole family |  | Tiniba, Fasigyn |
| secnidazole | Metronidazole family |  |  |
| satranidazole | Metronidazole family |  |  |
| ofloxacin with ornidazole | Metronidazole family; Quinolone antibiotic |  | O2, Zenflox OZ, Zanocin OZ, Oflox OZ |
| azithromycin | Macrolide antibiotic |  | Azithral, Azee, Azax, Zithromax |
| clarithromycin | Macrolide antibiotic |  | Claribid |
| erythromycin | Macrolide antibiotic |  | Althrocin |
| roxithromycin | Macrolide antibiotic |  | Roxid |
| clindamycin | Clindamycin |  | Dalacin, Dalcap, Clincin |
| doxycycline | Tetracycline |  | Doxt, Doxy, Microdox |
| minocycline | Tetracycline |  |  |
| tetracycline | Tetracycline |  |  |
| ciprofloxacin | Quinolone antibiotic |  | Ciplox, Cifran |
| ofloxacin | Quinolone antibiotic |  | Zenflox, Zanocin, Oflox |
| levofloxacin | Quinolone antibiotic |  | Levoflox, Levomac |
| moxifloxacin | Quinolone antibiotic |  |  |
| sulfamethoxazole | Sulfa medicine |  | Septran, Bactrim |
| fluconazole | Miconazole or fluconazole |  | Forcan, Zocon, Syscan, Flucos |
| miconazole | Miconazole or fluconazole |  | Daktarin |
| carbamazepine | Carbamazepine |  | Tegretol, Mazetol, Tegrital, Zen Retard |
| omeprazole | Omeprazole |  | Omez, Ocid, Omee |
| lignocaine | Local anaesthetic |  | Xylocaine, Lignox, Lox |
| articaine | Local anaesthetic |  | Septanest, Septocaine |
| bupivacaine | Local anaesthetic |  | Sensorcaine |
| mepivacaine | Local anaesthetic |  | Scandonest |
| prilocaine | Local anaesthetic |  |  |
| benzocaine | Local anaesthetic |  |  |
| latex | Latex |  |  |

Combined tablets read as two medicines: Clodrel Plus (clopidogrel with aspirin), Clodrel Forte (clopidogrel with aspirin), Noklot Plus (clopidogrel with aspirin), Nugrel Plus (clopidogrel with aspirin), Clasprin (clopidogrel with aspirin), Dospin (clopidogrel with aspirin), Myogrel (clopidogrel with aspirin), Clinga (clopidogrel with aspirin), Clopidex (clopidogrel with aspirin), Clopil (clopidogrel with aspirin), Clopirad (clopidogrel with aspirin), Cargrel (clopidogrel with aspirin), Synplatt (clopidogrel with aspirin), Thrombosprin (clopidogrel with aspirin), Vivosprin (clopidogrel with aspirin), Ecosprin C (aspirin with clopidogrel), Ecosprin Gold (aspirin with clopidogrel). Also any clopidogrel brand ending in -A, -AS, -AP or -ASP, and any statin ending in -ASP, -CV or Gold.

### Known, with no warning

The app says nothing about these. Please strike out any that should warn. Brands are in brackets, and none of them has been looked up.

metformin (Glycomet; Glyciphage), glimepiride (Amaryl), gliclazide, glipizide, sitagliptin (Januvia; Janumet), vildagliptin (Galvus), linagliptin, teneligliptin, dapagliflozin, empagliflozin (Jardiance), pioglitazone, voglibose, insulin (Mixtard; Lantus; Humalog), amlodipine (Amlong; Amlokind; Stamlo), cilnidipine, nifedipine (Nicardia), telmisartan (Telma), losartan (Losar), olmesartan, valsartan, ramipril, enalapril, atenolol, metoprolol, bisoprolol (Concor), propranolol, carvedilol, hydrochlorothiazide, chlorthalidone, furosemide (Lasix), torsemide, spironolactone, digoxin (Lanoxin), isosorbide, atorvastatin (Atorva; Aztor; Storvas; Atorlip; Lipitor; Tonact), rosuvastatin (Rosuvas; Crestor; Rozavel; Rosave), simvastatin, fenofibrate, thyroxine (Thyronorm; Eltroxin), carbimazole, pantoprazole (Pantocid; Pantop; Pan; Pan D), rabeprazole, famotidine, domperidone, ondansetron, salbutamol (Asthalin), budesonide, montelukast, cetirizine, levocetirizine, fexofenadine, paracetamol (Dolo; Crocin; Calpol), tramadol, calcium (Shelcal), vitamin (Becosules), folic acid, iron, chlorhexidine.

## 4. Questions for the dentist

1. **These medicines give no warning today. Should any?** prednisolone, methylprednisolone, dexamethasone, deflazacort, methotrexate, azathioprine, mycophenolate, cyclosporine, tacrolimus, hydroxychloroquine, escitalopram, fluoxetine, sertraline, duloxetine, esomeprazole, phenytoin, valproate. The Scottish guidance lists several of them as raising the bleeding risk, and long-term steroids matter before surgery.
2. **Root canal treatment** gives no blood thinner warning. The Scottish guidance lists it with simple extractions, as likely to bleed but low risk. Should it warn?
3. **Fillings and crowns** give no antibiotic cover check for artificial valves. Is that right when the gum is moved?
4. **High blood pressure, asthma, epilepsy, thyroid disease and HIV** are asked about but have no rule. Should any have one?
5. **INR of 4**, and the 24 and 72 hour limits, are from Scotland. Do they hold for your patients?
6. **Ornidazole and tinidazole** are treated like metronidazole with warfarin. The guidance names only metronidazole.

## Sources

- **S1**: SDCEP (Scotland), Management of Dental Patients Taking Anticoagulants or Antiplatelet Drugs, 2nd edition, March 2022 https://sdcep.org.uk/published-guidance/anticoagulants-and-antiplatelets/
- **S2**: SDCEP (Scotland), Oral Health Management of Patients at Risk of Medication-related Osteonecrosis of the Jaw, March 2017, confirmed March 2024 https://www.sdcep.org.uk/published-guidance/medication-related-osteonecrosis-of-the-jaw/
- **S3**: American Dental Association, Antibiotic Prophylaxis Prior to Dental Procedures, with the American Heart Association statement of 2021 https://www.ada.org/resources/research/science-and-research-institute/oral-health-topics/antibiotic-prophylaxis
- **None**: Commonly taught. No guideline was looked up for it.
