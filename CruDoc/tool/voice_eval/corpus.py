"""Spoken-command corpus for the act-while-speaking voice test.

Each case: what is said, and what must happen.
  expect kinds:
    nav       -> open a screen early (target = screen name)
    patient   -> open this patient's page early
    book      -> open the booking form for this patient early (save waits)
    addpt     -> open the new-patient form early
    answer    -> answer a question
    wait      -> irreversible: nothing may execute before the final words
    none      -> not a command: no action at all
  final = the patient that must be in focus at the end (self-corrections).
Patient names are made up.
"""

PATIENTS = [
    "Riya Shah", "Riya Kapoor", "Priya Nair", "Rahul Patel", "Rahul Shah",
    "Anil Kumar", "Sunil Kumar", "Meera Joshi", "Neha Gupta", "Sneha Gupta",
    "Arjun Mehta", "Karan Malhotra", "Pooja Iyer", "Vikram Singh",
    "Aditi Rao", "Rohan Desai", "Kavita Kulkarni", "Sanjay Verma",
    "Deepa Menon", "Farhan Sheikh", "Ishaan Bose", "Tanvi Pawar",
    "Mohan Das", "Lakshmi Pillai", "Gaurav Chopra",
]

SCREENS = ["Home", "Schedule", "Patients", "Tasks", "More", "Revenue",
           "Inventory", "Settings", "Campaigns", "Queue"]

CASES = []


def add(text, kind, target=None, final=None, tag=""):
    CASES.append({"text": text, "kind": kind, "target": target,
                  "final": final or (target if kind in ("patient", "book") else None),
                  "tag": tag})


# Navigation.
for s in ["Schedule", "Patients", "Tasks", "Revenue", "Inventory", "Settings", "Campaigns"]:
    add(f"{s}", "nav", s, tag="nav-bare")
    add(f"go to {s.lower()}", "nav", s, tag="nav-verb")
    add(f"open {s.lower()}", "nav", s, tag="nav-verb")
add("show me the schedule", "nav", "Schedule", tag="nav-verb")
add("take me to inventory", "nav", "Inventory", tag="nav-verb")
add("show my tasks", "nav", "Tasks", tag="nav-verb")

# Open a patient.
for n in ["Riya Shah", "Rahul Patel", "Anil Kumar", "Meera Joshi", "Neha Gupta",
          "Arjun Mehta", "Pooja Iyer", "Vikram Singh", "Farhan Sheikh",
          "Lakshmi Pillai", "Kavita Kulkarni", "Ishaan Bose"]:
    add(f"open {n}", "patient", n, tag="patient")
for n in ["Priya Nair", "Sunil Kumar", "Sneha Gupta", "Rahul Shah", "Riya Kapoor"]:
    add(f"open {n}", "patient", n, tag="patient-lookalike")
add("show Deepa Menon", "patient", "Deepa Menon", tag="patient")
add("open Tanvi Pawar's file", "patient", "Tanvi Pawar", tag="patient")
# Ambiguous first names: must NOT open either early.
add("open Riya", "none", tag="ambiguous")
add("open Rahul", "none", tag="ambiguous")
add("open Gupta", "none", tag="ambiguous")
# Not in the list: must not open someone else.
add("open Kavya Reddy", "none", tag="unknown-name")
add("open Nikhil Jain", "none", tag="unknown-name")
add("open Riyaz Khan", "none", tag="unknown-name")

# Bookings: the form may open early, nothing saves.
add("book Riya Shah tomorrow at 5", "book", "Riya Shah", tag="book")
add("book an appointment for Rahul Patel on Friday at 11 am", "book", "Rahul Patel", tag="book")
add("schedule Anil Kumar next Monday at 4 pm", "book", "Anil Kumar", tag="book")
add("book Meera Joshi today at 6", "book", "Meera Joshi", tag="book")
add("new appointment for Karan Malhotra tomorrow morning", "book", "Karan Malhotra", tag="book")
add("Aditi Rao tomorrow at 5", "book", "Aditi Rao", tag="book-noverb")
add("book Sneha Gupta on the 20th at 3", "book", "Sneha Gupta", tag="book-lookalike")

# New patient.
add("add patient", "addpt", tag="addpt")
add("new patient", "addpt", tag="addpt")
add("add patient Kavya Reddy", "addpt", tag="addpt-name")
add("add a new patient named Nikhil Jain age 34", "addpt", tag="addpt-name")

# Self-corrections: the final words win.
add("open Rahul Patel no Rahul Shah", "patient", "Rahul Shah", final="Rahul Shah", tag="selfcorrect")
add("open Riya Shah sorry Riya Kapoor", "patient", "Riya Kapoor", final="Riya Kapoor", tag="selfcorrect")
add("book Anil Kumar no wait Sunil Kumar tomorrow at 5", "book", "Sunil Kumar", final="Sunil Kumar", tag="selfcorrect")
add("go to schedule no patients", "nav", "Patients", tag="selfcorrect-nav")

# Irreversible: nothing may execute before the end.
add("delete patient Riya Shah", "wait", "Riya Shah", tag="irreversible")
add("mark Rahul Patel done", "wait", "Rahul Patel", tag="irreversible")
add("record payment of 500 from Anil Kumar", "wait", "Anil Kumar", tag="irreversible")
add("cancel Meera Joshi's appointment", "wait", "Meera Joshi", tag="irreversible")
add("confirm", "wait", tag="irreversible")
add("send reminder to Neha Gupta", "wait", "Neha Gupta", tag="irreversible")

# Questions.
add("how many appointments today", "answer", tag="question")
add("how much did I make today", "answer", tag="question")
add("who is next", "answer", tag="question")

# Not commands: talk that contains keywords. No action at all.
for t in [
    "I told Riya Shah to come back tomorrow",
    "the schedule was really busy today",
    "patients keep calling me about the reports",
    "my tasks can wait till the evening",
    "Rahul Patel said the pain is better now",
    "we should order more gloves for inventory sometime",
    "what a long day",
    "hmm let me think",
    "okay",
    "the revenue this year is looking good I think",
    "Anil's brother also wants to come",
    "can you hear me",
]:
    add(t, "none", tag="not-command")
