# Onboarding architecture

The first-run guide registers the owner and verifies the selected model.
After successful verification, it records completion and opens `/agents`.
The owner can then create the first Agent definition.

## Ownership

| Fact | Owner |
| --- | --- |
| Current setup step and setup messages | The transient Onboarding Guide Agent |
| Owner identity | Accounts |
| Encrypted provider credentials and model aliases | Inference |
| Current model selection and verification | The transient Onboarding Guide Agent |
| Durable setup completion | The `onboarding.completed` setting |
| Saved definitions | Agents |

The Guide Session keeps setup state in memory across browser reconnects.
A process restart can lose transient steps. The durable completion flag
controls access after setup. Keep the registration profile and owner access
checks at the entry point.

## Model verification

Onboarding uses `Jidoka.Inference.scan/1` for findings, model choices, and
a recommendation. It offers models with known chat support or unknown
capabilities. The owner selects and confirms a model. Onboarding sends a short
text request to the selected model and records verification in the Guide Agent. A failed
probe keeps the owner on the setup page. The owner can retry or select
another model. A retry after successful verification reuses that result.

The owner can manage model aliases on the Settings page. Existing
`models.<alias>` values apply to scan recommendations.
