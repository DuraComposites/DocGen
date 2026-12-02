<!-- Dura Composites Ltd. — DocGen fork design note. Not built. -->

# Copy recipients and draft documents

Status: **design only**. Nothing here is built. It started as issue #25 (copy recipients and review-only drafts) and is now two separate pieces of work:

| Part               | Issue | Summary                                                                                                   |
| ------------------ | ----- | --------------------------------------------------------------------------------------------------------- |
| A. Copy recipients | #25   | A person on a signature request who receives the document but never signs                                 |
| B. Draft documents | #29   | Generate a PDF as a watermarked DRAFT or as Final, chosen at generation time; drafts never go into e-sign |

The first version of this note had review-only drafts as signature requests with view-only links. That is dropped: a draft is a flat PDF sent as an attachment, the same way documents are sent today, and **e-sign only ever handles final documents**. That keeps one route that works now (send a PDF) and later (e-sign as the default for final documents).

---

## A. Copy recipients (#25)

### Decisions

| Topic                      | Decision                                                                                                    |
| -------------------------- | ----------------------------------------------------------------------------------------------------------- |
| What a copy can do         | View only: no signature, no decline, no consent, no inputs                                                  |
| When a copy hears about it | Chosen per copy recipient on the send screen: **On send** (now) or **When complete**                        |
| Audit                      | None beyond the normal visit log (`DocGenSignerVisits`)                                                     |
| Reminders                  | None                                                                                                        |
| Completion                 | Never holds it up; every copy gets the Completion Confirmation with the signed PDF                          |
| Revoke                     | Copies told **On send** get the revoked email (they knew about the request); **When complete** copies don't |

### Data model

| Object / class                        | New member                                                                     | Notes                                                                             |
| ------------------------------------- | ------------------------------------------------------------------------------ | --------------------------------------------------------------------------------- |
| `DocGen_Signer__c`                    | `Recipient_Type__c` picklist: `Signer`, `Copy`                                 | Blank means `Signer`, so existing rows keep working                               |
| `DocGen_Signer__c`                    | `Copy_When__c` picklist: `On_Send`, `On_Completion`                            | Only read for copies. Default `On_Send`                                           |
| `DocGenSigner` (global Flow type)     | `recipientType`, `copyWhen` (Strings)                                          | Adding global members is allowed in a managed package; removing them later is not |
| Send screen (`docGenSignatureSender`) | Per recipient: **Signs / Copy**; for a copy, **Send now / Send when complete** |                                                                                   |

A template-level default per role (for example, "the second role is always a copy") can come later.

### Behaviour

- **On send copies** get the Signature Request email at send time, whatever the signing order, with a view link. The link opens the signing page in the read-only mode that sequential signing already uses for a signer whose turn hasn't come (#16), with a banner: "You have been sent a copy for your information. No signature is needed." They need the email code only if the request requires verification. The link stays valid until the request expires.
- **When complete copies** get no email and no link until the end. They need no token, page or code: they are just extra recipients of the Completion Confirmation.
- **Completion:** every "has everyone signed?" check counts only `Recipient_Type__c != 'Copy'`. Known places: `DocGenSignatureService` (remaining signers), the finalizers, `DocGenSignatureStatusController`, and the `{#Signatures}` live rows, which leave copies out.
- **Sequential signing:** copies don't take a turn.
- **Reminders:** `DocGenSignatureReminderSchedulable` and `DocGenSignatureReminderRules` skip copies.
- **Status:** a copy's own `Status__c` goes Pending → Viewed only. The Signature Status card shows copies separately from signers.

### Emails

No new email types. Two flags for the #24 conditional sections, set per recipient:

| Flag       | True when               | Emails                                              |
| ---------- | ----------------------- | --------------------------------------------------- |
| `IsSigner` | The recipient signs     | Request, Reminder, Revoked, Completion Confirmation |
| `IsCopy`   | The recipient is a copy | Request, Revoked, Completion Confirmation           |

Example in the request email:

```html
{#if IsCopy}
<p>You have been sent a copy for your information. No signature is needed.</p>
{/if} {#if IsSigner}
<p>Please review and sign by {ExpirationDate}.</p>
{/if}
```

The `IsDraft` flag reserved in #24 is no longer needed: drafts never go through e-sign emails.

### Build order

1. Fields, `DocGenSigner` members, Flow input mapping; completion and reminder checks skip copies. Tests on the counts.
2. When complete copies: added to the Completion Confirmation.
3. On send copies: request email, read-only page mode, revoked email.
4. `IsSigner` / `IsCopy` flags, editor chips and preview switches.
5. Send screen and Signature Status card.

---

## B. Draft documents (#29)

### Decisions

| Topic                      | Decision                                                                                                                         |
| -------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| Who chooses Draft or Final | The user, at generation time                                                                                                     |
| Output                     | PDF only                                                                                                                         |
| Watermark                  | A diagonal "DRAFT" image on every page                                                                                           |
| Saved to the record        | Yes, with the file name prefixed `DRAFT - `                                                                                      |
| E-sign                     | Drafts never go into a signature request                                                                                         |
| Validity                   | No link to expire. The template shows the record's own validity date (for example a quote's expiry), the same on draft and final |

### What the renderer already does

`DocGenHtmlRenderer.overrideWatermarkCvId` puts a full-page watermark image on every page, using a `position:fixed` overlay that Flying Saucer repeats on each page. It works for HTML templates (`injectAdminWatermarkIntoHtml`) and for Word templates rendered to PDF (`convertToHtml`). Today `DocGenService.applyWatermarkOverride` fills it from the template version's `Watermark_Image_CV_Id__c`.

A template can already do a conditional watermark by hand, keyed on a record field:

```html
{#IF Status__c != 'Presented'}
<div
    style="position:fixed; top:50%; left:50%; width:480px; height:160px; margin-left:-240px; margin-top:-80px; z-index:0;"
>
    {%asset:draft:480x160}
</div>
{/IF}
```

That needs every template edited and follows the record's status, not the user's choice. The package route below needs no template changes and works for Word templates too.

### Design

| Piece                   | Change                                                                                                                                                                                                                           |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Setting                 | `DocGen_Settings__c.Draft_Watermark_Asset_Key__c`: the Shared Asset holding the DRAFT image (a transparent PNG with diagonal text; CSS 2.1 can't rotate text, so it has to be an image). **DocGen → Settings** shows a picker    |
| Template                | `DocGen_Template__c.Offer_Draft__c` checkbox. Only templates with PDF output and this ticked offer the choice                                                                                                                    |
| Generation              | A draft render sets `overrideWatermarkCvId` to the asset's latest file, replacing any template watermark for that render, and prefixes the file title with `DRAFT - `                                                            |
| Runner (`docGenRunner`) | For a template that offers drafts, a required **Draft (watermarked) / Final** choice, with no default, so nobody sends a final by accident or a draft by habit                                                                   |
| Flow                    | **Generate Document** (`DocGenFlowAction`) gets an `isDraft` Boolean input; a Flow-driven launcher asks the question on its own screen and passes it                                                                             |
| E-sign guard            | The record-PDF picker for signature requests (#412 attachments) leaves out files whose title starts with `DRAFT - `, and the server refuses them. A signature request renders its own document fresh, so it can never be a draft |
| Missing asset           | Draft chosen but no asset set or no file: the generation fails with "Set a draft watermark in DocGen → Settings", never a silent unwatermarked PDF                                                                               |

### Where the choice appears

**In the runner, only for templates that offer drafts, plus the Flow input.**

- The runner is where a user already picks the template and output, so the question sits next to the decision it changes. Templates that never need drafts (certificates, delivery notes) don't show it.
- A launcher built in Flow, such as a quote's generate button or print card, asks Draft or Final on its own screen and passes `isDraft`. That's where an org's own rules go, for example only offering Final once a quote is approved. The package doesn't need to know about quote statuses.
- Bulk generation and packets: not in the first version (always Final).

This also gives a route to making e-sign the default later: when an org is ready, a launcher's Final route can become "Send for e-signature" instead of "Generate PDF", while Draft stays a flat PDF. That is a launcher change, not a package change.

### Build order

1. Setting and asset picker; template checkbox; the draft render (watermark override and file title), with tests on HTML and Word templates.
2. Runner choice; Flow `isDraft` input.
3. E-sign guard in the attachment picker and server.
4. Guide article and the fork README.

### Open questions

1. Final file names: no change, or `FINAL - ` to match?
2. Should a draft generation also be recorded somewhere visible on the record (for example "last draft generated on" for the launcher to show), or are the saved files enough?
