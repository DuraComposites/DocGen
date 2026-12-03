<!-- Copyright Dura Composites Ltd. Licensed under the Apache License, Version 2.0. -->

A document such as a quotation is often sent as a PDF before it is final. A **draft** makes that obvious: it has DRAFT across every page and is saved as `DRAFT - <title>`. The person generating the PDF chooses **Draft (watermarked)** or **Final** each time, and drafts can never be sent for signature.

**Before you start:** DocGen 1.4.0 or later, a template that produces a PDF, and the DocGen Admin permission set for the set-up.

#### What a draft is

|                           | Draft                                                     | Final                                |
| ------------------------- | --------------------------------------------------------- | ------------------------------------ |
| Watermark                 | The org's draft watermark, replacing the template's own   | The template's own watermark, if any |
| File name                 | `DRAFT - <title>`                                         | The normal title                     |
| Can be attached to e-sign | No: hidden from the picker and refused if sent            | Yes                                  |
| Recorded on the record    | Nothing extra: the saved `DRAFT - ` files are the history | Nothing extra                        |
| Template edits needed     | None                                                      | None                                 |

Drafts are **PDF only**, from Word, HTML and Canvas templates. Bulk generation, document packets and fillable-PDF templates always produce finals.

#### Set it up

1. **Make the watermark image.** A transparent PNG the shape of your page (portrait A4 or Letter) with diagonal "DRAFT" text in a light colour. It is stretched to fill the page, so draw it at page proportions. PDF output can't rotate text, so the diagonal has to be in the image. It is drawn inside the page margins only and never over the header or footer, so keep the text inside the body area (see the watermark limits in [page layout](#page-layout)).
2. **Upload it as a Shared Asset.** Open **DocGen → Assets → Images**, choose **New Asset**, and upload the PNG.
3. **Choose it as the draft watermark.** On the same tab, under **Draft watermark**, pick the asset and choose **Save**.
4. **Turn drafts on for each template that needs them.** Open the template, find **Visibility & Sort**, and switch on **Offer Draft**. Only PDF templates with it on ask the question. Templates that never need drafts, such as certificates or delivery notes, leave it off.

To change the image later, upload a new version of the same asset. Every draft from then on uses it, with no template changes.

#### Generate a draft or a final

In the **Generate Document** panel, choose a template that offers drafts. A **Draft or Final** choice appears, with neither selected, so nobody sends a final by accident or a draft by habit. **Create Document** stays disabled until you choose. Switching template asks again.

The choice works with **Download**, **Save to Record**, **Save & Download** and **Combine with existing PDFs**.

Very large documents that DocGen builds in the background (thousands of child rows) can't be generated as drafts yet. The runner says so; choose Final for those.

#### From a Flow

The **Generate Document** action has a **Draft (watermarked)** input. Set it to `true` for a draft. This is where an org's own rules belong: for example, a quote launcher can ask Draft or Final on its own screen and only offer Final once the quote is approved.

If the draft can't be made, the action returns **Success** = false and the reason in **Error Message**. Other requests in the same batch carry on.

#### Drafts and e-sign

Drafts never go into a signature request:

- The **attach PDFs from this record** list on the send screen leaves out files whose title starts with `DRAFT - `.
- If one is sent anyway (by a Flow or an older screen), the send is refused with "is a draft. Drafts can't be sent for signature".
- A signature request renders its own document fresh, so the signed document is always a final.

#### Troubleshooting

| Message                                                    | Fix                                                                                                   |
| ---------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Set a draft watermark in DocGen → Assets → Draft watermark | No watermark is chosen, or the chosen asset has no image. Do steps 2 and 3 above.                     |
| The template "…" does not offer drafts                     | A Flow asked for a draft from a template without **Offer Draft**. Switch it on, or pass `false`.      |
| Drafts are PDF only                                        | The template or the Flow's **Output Format Override** produces Word, PowerPoint or Excel.             |
| Too many rows to generate as a draft                       | The document needs the large-document background build. Generate it as Final.                         |
| The watermark is missing from the PDF                      | Check the asset is **Active** and its latest version is a PNG or JPEG, then generate the draft again. |
