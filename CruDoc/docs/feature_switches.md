# Turning a feature off

Some features can be turned off for everyone without a new version of the app.

1. Open the Firebase console for `svayatta-crudoc-dev`, then Remote Config.
2. Add the parameter below, type Boolean. Set its default value to `false`.
3. Publish.

An open app follows within the hour. A closed one follows shortly after it opens. Set the value to `true`, or delete the parameter, to turn the feature on again. Nothing recorded is deleted.

| Parameter | What goes away | If the parameter is missing |
|---|---|---|
| `untreated_finder` | "Not done yet" on Treatment plans, the line on the patient and at the visit, and the suggestion | On |
| `home_reports` | The Done buttons and pain question on the patient's page, and the physio's line and suggestions | On |
| `scribe_red_flags` | Scribe asking about what the patient may have said | Off |

`home_reports` is read by the server too, for the patient's page, and only its default value counts there: a condition for some clinics changes the app and not the page.

The first time `home_reports` is turned off, open a patient's link to see that the Done buttons are gone. If they are not, look in the logs of `carePage` for "home_reports switch not read": the server's account may need the Firebase Remote Config Viewer role.

The dental and physio rules are not here. They stay off until they are signed.
