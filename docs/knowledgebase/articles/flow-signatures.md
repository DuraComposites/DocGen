<!-- Modified by Dura Composites Ltd. -->

Create a signing request automatically when a record is ready for approval or acceptance.

**Before you start:** Test the template, signature roles, public signing path, and email sender manually. This article is for a Flow builder.

#### Read the template's signers

To build one signer row per role from the template itself, add **DocGen: Get Template Signers** first.

| Input                                    | What to supply             |
| ---------------------------------------- | -------------------------- |
| **Template API Name** or **Template Id** | The template you will send |

| Output                   | What it holds                                                                                                                                                                 |
| ------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Signers**              | A collection of **DocGenTemplateSigner**: **role** (from `{@Signature_Role:Order:Type}`, underscores as spaces) and **signingOrder**, one per role, in signing order          |
| **Has Signatures Block** | True when the template has a `{#Signatures}` repeating block, so the document can take signers beyond its fixed roles                                                         |
| **Form Fields**          | The template's signer inputs, as **DocGenTemplateField**: **key**, **label**, **required**. Offer them per signer and pass the chosen keys in each signer's **formFieldKeys** |

A role used by several tags appears once, at its lowest order. Pass each **role** unchanged as the signer's role: it is what places the signature.

Store **Signers** in an Apex-Defined collection variable of type **DocGenTemplateSigner**. To check the output, use Flow Builder's **Debug**. Calling the action through the REST actions endpoint (`/actions/custom/apex/…`) shows **Signers** as an empty list followed by "Type cannot be serialized", because that API can't return Apex-defined types; the action itself is working.

#### 1. Prepare the signer resources

Create a single **Apex-Defined** variable using the packaged **DocGenSigner** class and a collection variable of the same type.

Assign the single signer's fields:

| Field             | Example                                                                                                                        |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| **name**          | Your Contact's full name                                                                                                       |
| **email**         | Your Contact's email                                                                                                           |
| **role**          | `Customer`, matching `{@Signature_Customer:1:Full}`                                                                            |
| **contactId**     | The Contact ID, when available                                                                                                 |
| **formFieldKeys** | The input keys this person fills, comma-separated (used with Assign Inputs Per Signer)                                         |
| **recipientType** | `Signer` (blank, the default) or `Copy` for someone who only receives the document                                             |
| **copyWhen**      | For a copy: `On_Send` (blank, the default) sends a view-only link now; `On_Completion` sends nothing until everyone has signed |

Add the populated signer to the collection. Repeat for additional people.

A copy recipient never signs, so it needs no role and no inputs, and it never holds up completion. At least one person must sign: a request where everyone is a copy is refused. An unknown **recipientType** or **copyWhen** stops the Flow with an error rather than guessing.

#### 2. Create the request

Add **DocGen: Create Signature Request** and set:

| Input                                    | What to supply                                   |
| ---------------------------------------- | ------------------------------------------------ |
| **Template API Name** or **Template Id** | The tested template                              |
| **Related Record Id**                    | The record where the signed file belongs         |
| **Signers**                              | Your DocGenSigner collection                     |
| **Signing Order**                        | `Single`, `Parallel`, or `Sequential`            |
| **Send Branded Emails**                  | Leave on when DocGen should send the invitations |

Set expiration, message, and verification overrides only when your process needs them.

Store **Signature Request Id**, **Signer URLs**, **Email Status**, **Success**, and **Error Message**. Connect the **fault path**: invalid signature inputs can fault the interview before outputs are returned.

#### 3. Let the request finish the document

Follow the request's status. Once everyone signs, the signing workflow creates the completed PDF and certificate. Do not add a separate Generate Document action expecting it to supply the signed version; that can create an extra unsigned file.

#### In-session signing

A screen Flow can direct a signer to their returned signing URL. This keeps signing inside DocGen's audited signing surface. On a sequential request, signer URLs are returned in signer order; capture the first URL with a loop/assignment if the first person signs immediately.

The **Send Branded Emails = False** input suppresses the initial invitations. On sequential requests it does not suppress every later signer's automatic invitation. Choose one deliberate delivery approach to avoid duplicate invitations.

Legacy custom-signature actions do not accept modern v3 signer tokens. Use the returned DocGen signing link for current requests; see the [automation reference](https://github.com/DuraComposites/DocGen/blob/main/docs/reference/automation.md) for compatibility and advanced options.

Use [Collect signer answers](#signer-inputs) for `{?key}` fields, optional certificate entries, and single-signer record writeback.
