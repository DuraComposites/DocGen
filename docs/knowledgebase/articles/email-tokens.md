<!-- Modified by Dura Composites Ltd. -->

Signing-email tokens belong to the **Email Templates** editor. They are not the document's Salesforce field-query syntax. Their values are supplied by the type of email being sent.

#### Choose the email before choosing a token

Open **DocGen → Email Templates**, pick the **Brand**, then the email type. The editor offers these insertable tokens for each type:

| Email                     | Editor tokens                                                                                                                                                                                                                                       |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Signature Request         | `{SignerName}`, `{SenderName}`, `{CompanyName}`, `{DocumentTitle}`, `{RoleName}`, `{Message}`, `{ActionButton}`, `{DocumentInfo}`, `{SecurityNote}`, `{SignatureUrl}`, `{ExpirationHours}`, `{ExpirationDate}`, `{ExpirationDateTime}`, `{LogoUrl}` |
| Signature Reminder        | `{SignerName}`, `{SenderName}`, `{CompanyName}`, `{DocumentTitle}`, `{RoleName}`, `{Message}`, `{ActionButton}`, `{DocumentInfo}`, `{SecurityNote}`, `{SignatureUrl}`, `{ExpirationHours}`, `{ExpirationDate}`, `{ExpirationDateTime}`, `{LogoUrl}` |
| Email Verification Code   | `{VerificationCode}`, `{Pin}`, `{ExpirationMinutes}`, `{CompanyName}`, `{LogoUrl}`                                                                                                                                                                  |
| Signer Completed          | `{SignerName}`, `{RoleName}`, `{RequestId}`, `{RecordUrl}`, `{RequestUrl}`, `{CompanyName}`, `{LogoUrl}`                                                                                                                                            |
| All Signatures Complete   | `{Message}`, `{RequestId}`, `{RecordUrl}`, `{RequestUrl}`, `{CompanyName}`, `{LogoUrl}`                                                                                                                                                             |
| Signer Declined           | `{SignerName}`, `{RoleName}`, `{Message}`, `{RequestId}`, `{RecordUrl}`, `{RequestUrl}`, `{CompanyName}`, `{LogoUrl}`                                                                                                                               |
| Signature Request Revoked | `{SignerName}`, `{SenderName}`, `{CompanyName}`, `{DocumentTitle}`, `{RoleName}`, `{Message}`, `{RequestId}`, `{LogoUrl}`                                                                                                                           |
| Completion Confirmation   | `{SignerName}`, `{DocumentTitle}`, `{CompanyName}`, `{LogoUrl}`                                                                                                                                                                                     |

`{CompanyName}`, `{BrandColor}`, and `{LogoUrl}` are resolved through branding. `{Message}` is supplied by the send/template message when that email supports it. Missing or unknown ordinary tokens resolve to empty; a value visible in a generic sample preview is not proof that a production sender supplies it for every email type. In particular, do not assume `{DocumentTitle}` is supplied to every sender-notification type.

#### Dates and links

- `{ExpirationDate}` is the day the signing link stops working, for example "Friday 1 January 2027". `{ExpirationDateTime}` adds the time, for example "Friday 1 January 2027, 14:30". Both use the org's default time zone (Setup → Company Information), not the sender's or the signer's. They come from the request's expiry; a request sent before expiry dates existed expires 48 hours after it was created. `{ExpirationHours}` still works.
- `{RecordUrl}` links to the record the document was generated from, and `{RequestUrl}` to the signature request. Both are Lightning links on your org's My Domain, so they open for people who log in to Salesforce. They are blank when the request has no source record. Use them in the three emails to the sender: Signer Completed, All Signatures Complete and Signer Declined.

#### Show a section only when it applies

One email can serve documents with different settings. Wrap text in `{#if Flag}` … `{/if}` to send it only when the flag is true, or `{#if !Flag}` … `{/if}` to send it only when it is false:

```html
<p>{#if RequiresVerification}You will be asked to confirm your email address with a one-time code.{/if}</p>
{#if HasMessage}
<blockquote>{Message}</blockquote>
{/if}
```

| Flag                   | True when                                                                                                                                                                                                                            | Emails                                                                                                     |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------- |
| `RequiresVerification` | The request asks the signer for an email code (the request's resolved Require Email Verification; blank counts as on)                                                                                                                | Signature Request, Signature Reminder                                                                      |
| `HasMessage`           | Request and reminder: the sender typed a message, or a default applies (the template's Default Email Message or the org's signature email message); DocGen's own generic line does not count. Other emails: `{Message}` is not blank | Signature Request, Signature Reminder, All Signatures Complete, Signer Declined, Signature Request Revoked |
| `IsSigner`             | The recipient signs                                                                                                                                                                                                                  | Signature Request, Signature Reminder, Signature Request Revoked, Completion Confirmation                  |
| `IsCopy`               | The recipient is a copy, sent the document for information only (see [Copy people in](#sign-template))                                                                                                                               | Signature Request, Signature Request Revoked, Completion Confirmation                                      |

Rules:

- Sections work in the subject, the HTML body and the plain-text body.
- Flags only: no `and`, `or` or comparisons, just `!` for "not". Write two sections for either/or.
- Sections cannot be nested. A section ends at the first `{/if}` after it.
- A flag the email doesn't know counts as false, so `{#if !Flag}` text is sent.
- Exactly one of `IsSigner` and `IsCopy` is true on each email. For example, in the request email: `{#if IsCopy}<p>You have been sent a copy for your information. No signature is needed.</p>{/if}{#if IsSigner}<p>Please review and sign by {ExpirationDate}.</p>{/if}`. The editor preview starts with `IsSigner` on and `IsCopy` off.
- In the editor, the **Conditional sections** chips list the flags for the email type, and the switches above **Live Preview** show each branch. **Send Test** uses the switch settings too.

Values in HTML bodies are HTML-escaped. Shared assets use the separate `{%asset:asset-key}` syntax to resolve to a public image URL. In an email, write the `<img>` yourself; document asset tags use a different image-embedding path.

#### Upgraded from an earlier version? Add the Signature Request Revoked type

The **Signature Request Revoked** email goes to signers who had not signed when a request is revoked. Salesforce does not add new values to an existing packaged picklist when a package is upgraded, so an org that **upgraded** to 3.62 or later, rather than installing fresh, does not list this email type and does not get its default template record. The revoke email still sends, using DocGen's built-in text. A fresh install already has the type and the record.

To customize the revoke email in an upgraded org:

1. In Setup, open **Object Manager → Email Template → Fields & Relationships → Type**.
2. Under **Values**, add a value with the API name `Signature_Revoked` and the label `Signature Request Revoked (to signers)`. The API name must match exactly.
3. Open **DocGen → Email Templates**, choose **Signature Request Revoked**, edit it, and save.

Every other email type can be customized without this step.

#### Understand the widgets

| Widget               | Creates                               | Raw values to use for your own design |
| -------------------- | ------------------------------------- | ------------------------------------- |
| `{ActionButton}`     | Branded Review & Sign button          | `{SignatureUrl}`                      |
| `{DocumentInfo}`     | Document/role callout                 | `{DocumentTitle}`, `{RoleName}`       |
| `{SecurityNote}`     | Expiry note and fallback signing link | `{SignatureUrl}`, `{ExpirationHours}` |
| `{VerificationCode}` | Large verification-code block         | `{Pin}`, `{ExpirationMinutes}`        |

The widget's wording and inline styles are generated. A surrounding wrapper can change spacing, but it does not reliably rename or recolor the widget itself in email clients. Replace the widget with your own HTML when you need different wording. Keep the matching raw tokens so the real link or code is still present.

#### Example: a button with your own label

Use **Full custom HTML** when you want the entire email layout under your control:

```html
<table role="presentation" cellpadding="0" cellspacing="0">
    <tr>
        <td style="background:#193b57;padding:14px 28px;">
            <a href="{SignatureUrl}" style="color:#ffffff;text-decoration:none;font-weight:bold;">
                Review your proposal
            </a>
        </td>
    </tr>
</table>
<p>This link works until {ExpirationDate}.</p>
<p>If the button does not work, open <a href="{SignatureUrl}">{SignatureUrl}</a>.</p>
```

Use this on a request/reminder email that carries a signing URL. A custom verification email instead needs `{Pin}` and `{ExpirationMinutes}`. Never replace the real URL with the website homepage or a sample link from the preview.

#### Message and subject precedence

For supported single-template sends, the send-time custom message wins, then the template's **Default Email Message**, then the generic email wording. A send-time custom subject can also override that send's saved subject. Check packet/bulk sends separately; they use their saved email configuration.

Replies to the emails signers receive (request, reminder, revoked and completion confirmation) go to the person who created the request, not the org-wide address, so "reply to this email" in your wording reaches someone.

Choose the email type and brand, inspect the live preview, then use **Send Test** to an inbox you control before customer delivery. Public image access and a verified eligible sender remain necessary. The global `DocGenEmailTemplateService.render()` helper renders content; it does not send or invent request-specific tokens.
