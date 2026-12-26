# Physio referral rules to review

These are the fixed rules that decide how urgently the app says a physiotherapy patient should be sent on. **No physiotherapist or doctor has checked them yet, and the app does not use them.** It only asks the three new questions in part 3. Both must go through this page, change what is wrong and sign it first.

This page is made from the code. Do not edit it: note what is wrong, and the rule is changed in the app.

Rules code: **1BDDC986**. It changes when any rule changes, and a signature counts only for the code it was given to.

## How it works

- The physiotherapist answers each question Yes or No. The app adds up the Yes answers with the rules below.
- The most urgent rule that fits is shown first.
- It never says there are no red flags. With no Yes it says "Nothing noted", or how many questions were not asked.
- Until this page is signed, any Yes shows one message: "Red flag: refer before treating".

## 1. The rules

"Plan" is from the plan of 26 December 2026. "Added" came up while building and was not in that plan. The sources are at the end.

| No. | Patient says yes to | What the app says | Reason shown | Refer within | From | Source |
|---|---|---|---|---|---|---|
| 1 | Bladder or bowel changes | Send to hospital now | The nerves at the base of the spine may be pressed. A new change needs a scan today. | Now | Plan | S2 |
| 2 | Numbness around the saddle or perineum | Send to hospital now | The nerves at the base of the spine may be pressed. It needs a scan today. | Now | Plan | S2 |
| 3 | Symptoms down both legs **with** Weakness that is getting worse | Send to hospital now | Both legs, and getting weaker: the spinal cord or the nerves below it may be pressed. | Now | Added | S2 |
| 4 | Chest pain, or a tight chest on effort **with** Sudden breathlessness with no known cause | Send to hospital now | Think of the heart, or a clot in the lung. Do not let them travel alone. | Now | Plan | S4 |
| 5 | One calf swollen, warm or painful **with** Sudden breathlessness with no known cause | Send to hospital now | A clot in the leg may have reached the lung. | Now | Added | S3 |
| 6 | Sudden breathlessness with no known cause | Send to hospital now | Sudden breathlessness with no known cause can be a clot in the lung. | Now | Added | S3 |
| 7 | Chest pain, or a tight chest on effort | Refer before treating | If they have the pain now, or had it in the last 12 hours, send them to hospital now. | Doctor to set | Added | S4 |
| 8 | Weakness that is getting worse | Refer before treating | Weakness that is getting worse needs a doctor to look at the nerves. | Doctor to set | Plan | None |
| 9 | Symptoms down both legs | Refer before treating | Ask again about bladder, bowel and saddle numbness. If the leg symptoms are new, send them to hospital now. | Doctor to set | Added | S2 |
| 10 | One calf swollen, warm or painful | Refer before treating | It may be a clot. Do not massage or exercise the leg. | Doctor to set | Plan | S3 |
| 11 | Fever, chills or a recent infection, with neck or back pain (or if nobody has said where the pain is) | Refer before treating | Fever with neck or back pain can be an infection of the spine. | Doctor to set | Plan | S1 |
| 12 | Significant injury, with a fracture possible | Refer before treating | Rule out a fracture before any movement or loading. | Doctor to set | Plan | S1 |
| 13 | Any two or more from part 2 | Refer before treating | Together these need a doctor to look for a cause. | Doctor to set | Plan | None |

## 2. Notes

One of these alone shows "Take note" and no alarm. **Today each of them shows "refer before treating", so signing this makes them milder.**

| No. | Patient says yes to | Reason shown | From |
|---|---|---|---|
| 14 | Past history of cancer | New bone pain after a cancer needs a scan. | Plan |
| 15 | Unexplained weight loss | Ask how much, over how long, and whether they eat less. | Added |
| 16 | Night pain that rest and position do not ease | Ask again at the next visit whether it still wakes them. | Plan |
| 17 | Fever, chills or a recent infection, with no neck or back pain | Ask what the infection was and whether it has gone. | Added |
| 18 | Long-term steroid use | Bones can break with little force. Go gently. | Plan |
| 19 | Recent falls with no explanation | Check balance and the nerves before standing work. | Added |

## 3. All the red flag questions

"New" questions were added with these rules and are asked as soon as the update is out, signed or not.

| Question | Help shown under it | New |
|---|---|---|
| Bladder or bowel changes | Retention or incontinence can mean cauda equina compression |  |
| Numbness around the saddle or perineum | Also points at cauda equina compression |  |
| Weakness that is getting worse | Progressive neurological loss needs urgent review |  |
| Symptoms down both legs | Bilateral signs raise the suspicion of cord or cauda involvement |  |
| Chest pain, or a tight chest on effort | Can come from the heart, even when it feels like a muscle | New |
| Sudden breathlessness with no known cause | Can mean a clot in the lung | New |
| One calf swollen, warm or painful | Can mean a clot in the leg, above all after surgery or bed rest | New |
| Past history of cancer | New bone pain in someone with a cancer history needs imaging |  |
| Unexplained weight loss |  |  |
| Night pain that rest and position do not ease |  |  |
| Fever, chills or a recent infection | Raises the question of discitis or a septic joint |  |
| Significant injury, with a fracture possible |  |  |
| Long-term steroid use | Raises fracture risk even without much force |  |
| Recent falls with no explanation |  |  |

## 4. Questions for the physiotherapist and the doctor

1. **How soon** is "refer before treating"? Please write a time for each rule marked "Doctor to set".
2. **Unexplained weight loss** and **unexplained falls** are only a note on their own. Is that right?
3. **Fever with a hot, swollen joint** can be a joint infection. The app does not ask about the joint. Should it?
4. **Symptoms down both legs** alone is "refer before treating", with a line to send new ones to hospital. The English pathway sends new pain down both legs to hospital. Should this rule do the same?
5. **Changes in sexual function** are a sign of pressed nerves at the base of the spine and are not asked. Should they be?
6. **One calf swollen, warm or painful**: should the app also mark massage and exercise of that leg "Do not use", as it does for a known clot?
7. Is any question missing for your patients, such as past **tuberculosis**?

## Sources

- **S1**: IFOMPT, International Framework for Red Flags for Potential Serious Spinal Pathologies, 2020 https://doi.org/10.2519/jospt.2020.9971
- **S2**: GIRFT (England), National Suspected Cauda Equina Syndrome Pathway, February 2023, and its review for physiotherapists, 2024 https://www.csp.org.uk/journal/article/physiotherapy-journal-march-2024/national-suspected-cauda-equina-syndrome-pathway
- **S3**: NICE (England) NG158, Venous thromboembolic diseases https://www.nice.org.uk/guidance/ng158
- **S4**: NICE (England) CG95, Recent-onset chest pain, updated 2016 https://www.nice.org.uk/guidance/cg95
- **None**: Commonly taught. No guideline was looked up for it.
