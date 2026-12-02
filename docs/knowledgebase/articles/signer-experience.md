<!-- Modified by Dura Composites Ltd. -->

This is what to expect when someone opens a DocGen signing link.

#### Open the link

The invitation identifies the document. Open your own link; each person has a link assigned to them.

If email verification is required, request the code, check the intended inbox, and enter the code. Some requests pre-fill the email address. If verification is off, the link opens the signing document directly.

If you were sent a copy, the page says "You have been sent a copy for your information. No signature is needed." You can read the document; there is nothing to sign. You get the signed PDF by email once everyone has signed.

#### Review and complete the fields

1. Read the document.
2. Follow the highlighted signing fields and progress counter.
3. At a signature or initials field, draw with your mouse/finger or type the value.
4. Choose **Save** to return to the document or **Save & Next** to continue to the next field when offered.
5. Complete any requested date fields.
6. Tick the consent box and choose **Finish & Submit**. On a document without signing fields, the consent box sits under the signature, so you sign and submit in one step.

The consent wording can differ by document: each template can set its own **Signing consent text**. The exact words you agreed to are kept with your signature and printed on the certificate.

Drawing and typing are alternative ways to fill a signature. Clear the current value before switching methods.

**Date signed** fields fill automatically. A **Date picker** field needs a date you select.

![The signer can type or draw in the signature dialog before moving to the next field](docs/images/userguide/v3.60/signer-enter-signature.png)

#### After signing

If other people still need to sign, you may see a waiting confirmation. On a document with a `{#Signatures}` block, people who open their link after you see your signature and date in the block; the others still show as Pending. When everyone finishes, DocGen creates the completed file on the related Salesforce record. Depending on the request's delivery settings, completion emails can also carry the finished file.

Active verification and signing screens can use the selected company's branding. The final success and waiting-for-other-signers cards are intentionally plain.

#### If you need to stop

Some signing flows allow you to leave and resume through the same link while it remains valid; verification may be required again. If **Decline** is offered, use it to decline and optionally explain why. Contact the sender if the document or recipient details are wrong.

#### If the link does not work

Ask the sender to check whether it expired, was revoked, was replaced by a resend, or has already been completed. Use the newest link after a resend. On a sequential request, your turn may not have started yet.
