<!-- Dura Composites Ltd. — DocGen fork design note for issue #25. Not built. -->

# Recipient types: copy recipients and review-only drafts (#25)

Status: **design only**. Nothing here is built. It builds on the conditional sections from #24, which reserve the flags `IsSigner`, `IsCopy` and `IsDraft`.

## What we're adding

1. **Copy recipients.** A person on a signature request who can view the document and nothing else.
2. **Review-only drafts.** A request nobody signs: everyone gets a view-only link, for example a draft quotation the customer can look at while it is being finalised.

## Decisions already made

| Topic                      | Decision                                                                                                                                          |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Copy recipient on the page | View only: no signature, no decline, no consent, no inputs                                                                                        |
| Copy recipient audit       | None beyond the normal visit log (`DocGenSignerVisits`)                                                                                           |
| Copy recipient reminders   | None                                                                                                                                              |
| Copy recipient and status  | Never holds up completion                                                                                                                         |
| Copy recipient at the end  | Gets the Completion Confirmation with the final PDF                                                                                               |
| Draft watermark            | "DRAFT" on the document where the renderer allows it                                                                                              |
| Draft link                 | Never expires                                                                                                                                     |
| Draft validity             | The email and the page still show a "valid until" date, so the reader knows prices or terms are not held for ever                                 |
| How a draft is chosen      | The package takes an **explicit input** (send screen and Flow). Whether the sender picks it or a Flow derives it from the record is up to the org |

## Data model

| Object / class                        | New member                                                                           | Notes                                                                                                                                                 |
| ------------------------------------- | ------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| `DocGen_Signer__c`                    | `Recipient_Type__c` picklist: `Signer`, `Copy`                                       | Blank means `Signer`, so every existing row keeps working. Copy rows still get a `Secure_Token__c` (that is the view link) and a `Sort_Order__c`.     |
| `DocGen_Signature_Request__c`         | `Review_Only__c` checkbox                                                            | Not `Status__c = 'Draft'`: that value already means "prepared, not sent yet" (`DocGenSignaturePreparationController`, `DocGenSignatureImmutability`). |
| `DocGen_Signature_Request__c`         | `Valid_Until__c` date                                                                | The "valid until" date for a review-only request. Separate from `Expires_At__c` so link expiry and the shown validity date can't be confused.         |
| `DocGenSigner` (global, Flow type)    | `recipientType` (String)                                                             | `Signer` (default) or `Copy`. Adding a global member is allowed in a managed package; removing it later is not.                                       |
| **DocGen: Create Signature Request**  | `reviewOnly` (Boolean), `validUntil` (Date)                                          | Explicit inputs. `reviewOnly` true turns every recipient into a viewer. `validUntil` defaults from the template's expiry days when blank.             |
| Send screen (`docGenSignatureSender`) | Per recipient: Signs / Copy. Per request: Send for review only (draft) + Valid until | The checkbox and the date sit with the existing expiry and reminder options.                                                                          |

A template-level default per signer role (for example, the second role is always a copy) can come later; the send-time choice is enough to start.

## Behaviour

### Copy recipients

- **Signing page:** opens in the read-only mode that sequential signing already uses for a signer whose turn hasn't come (#16), with a banner "You have been sent a copy for your information. No signature is needed." No consent box, no inputs, no decline.
- **Verification:** a PIN only when the request requires verification, the same as signers.
- **Completion:** every "has everyone signed?" check counts only `Recipient_Type__c != 'Copy'`. Known places: `DocGenSignatureService` (remaining signers, line ~115), the finalizers, `DocGenSignatureStatusController`, and the `{#Signatures}` live rows, which should leave copies out.
- **Sequential signing:** copies don't take a turn. They get their email at send time (see open question 3).
- **Reminders:** `DocGenSignatureReminderSchedulable` and `DocGenSignatureReminderRules` skip copies.
- **Revoke:** copies get the revoked email too (open question 4).
- **Completion Confirmation:** goes to signers and copies, with the final PDF, Reply-To the creator (#26).
- **Status:** a copy's own `Status__c` moves Pending → Viewed only.

### Review-only drafts

- Every recipient behaves as a copy (above). `Recipient_Type__c` is stamped `Copy` on all of them, so one code path serves both features.
- **Expiry:** `Expires_At__c` stays blank and the page's token check treats a review-only request as never expired. `DocGenSignatureExpiry.isExpired` has about 20 call sites in 7 classes; rather than change its signature, add `isExpired(DocGen_Signature_Request__c req)` that returns false when `Review_Only__c` and otherwise calls the existing rule, and move the request-level callers to it.
- **Reminders and completion:** none. The request stays Sent / Viewed until it is cancelled or the record moves on.
- **Watermark:** see below.
- **Going live:** a draft is never promoted. The live request is a new request (open question 5). Its history stays separate and its documents are rendered fresh.

### Emails

No new email types. The request, reminder, revoked and completion emails get three flags per recipient, computed in `DocGenSignatureEmailService`:

| Flag       | True when                                |
| ---------- | ---------------------------------------- |
| `IsSigner` | The recipient signs                      |
| `IsCopy`   | The recipient is a copy (also in drafts) |
| `IsDraft`  | The request is review-only               |

And one new value token, `{ValidUntil}`, formatted like `{ExpirationDate}` (#23). A draft request email might read:

```html
{#if IsDraft}
<p>This is a draft for your review; you don't need to sign it. Prices are valid until {ValidUntil}.</p>
{/if} {#if IsCopy}{#if !IsDraft}
<p>You have been sent a copy for your information.</p>
{/if}{/if}
```

The second line nests, which #24 does not allow. Either allow one level of nesting when #25 is built, or add a combined flag such as `IsCopyOnly` (copy on a live request). **Recommendation:** add `IsCopyOnly`; nesting makes the parser and the editor preview harder for little gain.

The editor shows the three flags for those four types and a switch for each in the preview.

### Watermark

What the renderer can do today:

| Source                              | How                                                                                                                                                                                                        | Works?                                     |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------ |
| HTML / Canvas templates (PDF)       | A `position: fixed` "DRAFT" block injected into the HTML before `Blob.toPdf`. Flying Saucer repeats fixed elements on every page. CSS 2.1 only: no `transform`, so the text is horizontal, or use an image | Yes                                        |
| Same, as an image                   | `DocGenHtmlRenderer.overrideWatermarkCvId` already takes a watermark image per template version; a packaged "DRAFT" image in a static resource could be set for review-only renders                        | Yes, and it can be diagonal                |
| Word templates rendered to PDF      | Same HTML path as above                                                                                                                                                                                    | Yes                                        |
| Word output (.docx)                 | Would need a header watermark shape in the DOCX                                                                                                                                                            | Not now: drafts are sent as PDF            |
| Uploaded PDFs, attached record PDFs | No server-side PDF stamping in Apex. The signing page already has pdf-lib (client-side merge, #412): stamp on screen only                                                                                  | Screen only; the file itself isn't changed |

**Recommendation:** the image route (`overrideWatermarkCvId` with a packaged DRAFT image) for rendered documents, because it already exists and survives every page; screen-only stamping for uploaded PDFs, with the page banner saying "Draft".

## Build order (when it's scheduled)

1. Fields, `DocGenSigner.recipientType`, Flow inputs; completion and reminder queries skip copies. Tests on the counts.
2. Signing page view-only mode for copies; visit log only.
3. Review-only: `Review_Only__c`, `Valid_Until__c`, the expiry overload, no reminders or completion.
4. Email flags `IsSigner`, `IsCopy`, `IsDraft`, `IsCopyOnly` and `{ValidUntil}`; editor chips and switches.
5. Watermark.
6. Send screen choices; Signature Status card shows copies and drafts.

Each step ships on its own behind the explicit inputs, so nothing changes for a request that doesn't use them.

## Open questions

1. **Draft vs live: who chooses?** The package takes `reviewOnly` either way. Does the org's quote flow set it from the quote's status (for example, not yet approved → review only), or does the sender tick it on the send screen, or both (Flow default, sender can change it)?
2. **Can a review-only request carry a signer?** For example, the customer reviews while an internal approver signs. The design says no: review-only means nobody signs. Keep it that simple?
3. **Copies on a sequential request:** email them at send time (they see the document early, unsigned), or only when everyone has signed (they get just the completion copy)? Decision so far says they "get the final copy"; is the first email wanted at all?
4. **Revoke:** should copies get the revoked email?
5. **Going live from a draft:** always a new request, or a "Send for signature" action on the draft that creates the live request from it (same recipients, new documents)? The design assumes a new request, with an optional convenience action later.
6. **Valid until:** from the template's expiry days, a date the sender types, or a field on the record (for example the quote's own expiry date)? The Flow input allows any of these; which one does the org use?
7. **Watermark wording and look:** "DRAFT" diagonal image, or "DRAFT – NOT FOR SIGNATURE" text across the top?
8. **Should a draft be cancelled automatically** when the live request for the same record is sent?
