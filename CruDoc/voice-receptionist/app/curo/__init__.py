"""
Curo AI: CruDoc's in-app chatbot (Gemini + LangGraph).

How a message travels, and where each guarantee lives:

    app ──(Firebase ID token)──▶ routes.py      auth.py verifies the token
         service.py   redacts names/phones/emails into markers (privacy.py)
         graph.py     screen (guardrails.py) → agent ⇄ tools → finish
         tools.py     every read/write goes to CruDoc's `curoData` Cloud
                      Function *as the signed-in user* (data.py), which runs
                      the clinic app's own permission checks; writes are only
                      proposed, and run when the user presses Confirm
         service.py   renders markers back into names for the user

The model only ever sees markers such as [[patient:<uid>]], never a name,
phone number or email, and nothing it is sent or says is logged.
"""
