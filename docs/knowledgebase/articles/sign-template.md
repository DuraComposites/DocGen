<!-- Modified by Dura Composites Ltd. -->

Generate a document from Salesforce information and send it for signature.

**Before you start:** The template is active, includes signature positions, and generates the expected PDF. External delivery needs the [signing-site and email setup](#setup-signatures).

#### Prepare the template once

In Canvas, add a **Signature** block and configure the role and type. In Word or HTML, reserve space and use a signature tag:

```text
Customer signature
{@Signature_Customer:1:Full}

Date signed
{@Signature_Customer:1:Date}
```

The role **Customer** must match the signer's role in the request. Keep each signature on its own line or in its own table cell with room around it.

The role decides where each person signs. When the template has role tags, the send screen offers those roles in a **Role** list, each role to one signer, and **Generate** waits until every role has a signer. Once every role is taken, an extra recipient starts as a copy, since they would have nowhere to sign. A template without role tags gets a Signatures block at the end; there the role is only the label on each person's line, typed freely (blank means Signer).

Use `Initials` for initials and `DatePick` for a date the signer chooses. Use `:inline` as a final suffix when you intentionally want a compact mark instead of the default signature card.

#### Send a request

1. Open the Salesforce record and find **DocGen Signature Sender**.
2. Click **New signature request → DocGen template**.
3. Choose the template, or several compatible templates for a packet.
4. Add each recipient from Contacts or enter their name and email.
5. For each recipient, choose **Signs** or **Copy (no signature)**, and pick each signer's **Role**. A copy has no role.
6. Choose the signing order.
7. Check expiration, verification, optional message, and other send settings.
8. Review and send.

| Order          | Use it when…                                      |
| -------------- | ------------------------------------------------- |
| **Single**     | Exactly one person signs                          |
| **Parallel**   | Everyone can receive an invitation at once        |
| **Sequential** | One person must finish before the next is invited |

These choices apply to template requests. The uploaded-PDF preparation path uses sequential signing.

#### Copy people in

A copy recipient receives the document for information only. They never sign, decline or fill anything in, they get no reminders, and they never hold up completion. In sequential signing they don't take a turn. For each copy, choose when they hear about it:

| Send the copy          | What the copy gets                                                                                                                                                                                           |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Send now**           | The request email straight away, with a view-only link. The document opens read-only with "You have been sent a copy for your information. No signature is needed." If the request is revoked, they are told |
| **Send when complete** | Nothing until everyone has signed: no email and no link                                                                                                                                                      |

Every copy gets the Completion Confirmation with the signed PDF. A copy sent now needs the email code only when the request asks for it. Copies get the same emails as signers, so use the `IsSigner` and `IsCopy` sections in [Email tokens](#email-tokens) to change the wording for them.

#### Send several documents together

A signature packet gives the signer one session for the selected templates. Review the complete packet, including every role and signing spot. Completion produces a combined signed PDF with its completion certificate.

#### Check the first request

In a test org, verify the signer sees the correct values and only their own signing fields. After completion, open the signed PDF and check its marks and certificate.

A normal **Generate** action produces an unsigned document. Completing a signing request is what produces the signed document and signing audit history.

Use [Signer Inputs](#signer-inputs) when the signer must supply values in addition to their signature.
