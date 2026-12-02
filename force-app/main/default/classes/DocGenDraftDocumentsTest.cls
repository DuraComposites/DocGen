/**
 * Dura Composites Ltd. (#29): draft documents. Covers DocGenDraftDocuments and the draft
 * hooks in DocGenService, DocGenController, DocGenPdfSaveQueueable, DocGenFlowAction and the
 * e-sign attachment guard.
 */
@IsTest
private class DocGenDraftDocumentsTest {
    private static final String ASSET_KEY = 'draft-watermark';

    @TestSetup
    static void setup() {
        insert new Account(Name = 'Draft Test Co', Industry = 'Technology');

        DocGen_Template__c tmpl = new DocGen_Template__c(
            Name = 'Draft Test Quote',
            Type__c = 'HTML',
            Output_Format__c = 'PDF',
            Base_Object_API__c = 'Account',
            Query_Config__c = 'Name, Industry',
            Offer_Draft__c = true
        );
        insert tmpl;
        ContentVersion body = new ContentVersion(
            Title = 'Draft Test Quote Body',
            PathOnClient = 'body.html',
            VersionData = Blob.valueOf('<html><body><h1>{Name}</h1></body></html>'),
            FirstPublishLocationId = tmpl.Id
        );
        insert body;
        insert new DocGen_Template_Version__c(
            Template__c = tmpl.Id,
            Content_Version_Id__c = body.Id,
            Is_Active__c = true
        );

        DocGen_Asset__c asset = new DocGen_Asset__c(
            Name = 'Draft watermark',
            Asset_Key__c = ASSET_KEY,
            Asset_Type__c = 'Image'
        );
        insert asset;
        insert new ContentVersion(
            Title = 'draft.png',
            PathOnClient = 'draft.png',
            VersionData = Blob.valueOf('png-bytes'),
            FirstPublishLocationId = asset.Id
        );

        DocGen_Settings__c s = DocGen_Settings__c.getOrgDefaults();
        s.Draft_Watermark_Asset_Key__c = ASSET_KEY;
        upsert s;
    }

    private static DocGen_Template__c tmpl() {
        return [SELECT Id, Name FROM DocGen_Template__c WHERE Name = 'Draft Test Quote' LIMIT 1];
    }

    private static Account acct() {
        return [SELECT Id FROM Account WHERE Name = 'Draft Test Co' LIMIT 1];
    }

    private static Id draftCvId() {
        DocGen_Asset__c a = [SELECT Id FROM DocGen_Asset__c WHERE Asset_Key__c = :ASSET_KEY LIMIT 1];
        return [SELECT Id FROM ContentVersion WHERE FirstPublishLocationId = :a.Id LIMIT 1].Id;
    }

    private static void clearSetting() {
        DocGen_Settings__c s = DocGen_Settings__c.getOrgDefaults();
        s.Draft_Watermark_Asset_Key__c = null;
        upsert s;
    }

    // ---------------------------------------------------------------- titles

    @IsTest
    static void draftTitlePrefixesOnce() {
        System.assertEquals('DRAFT - Quote 1', DocGenDraftDocuments.draftTitle('Quote 1'));
        System.assertEquals('DRAFT - Quote 1', DocGenDraftDocuments.draftTitle('DRAFT - Quote 1'), 'Prefix only once');
        System.assertEquals('DRAFT - Document', DocGenDraftDocuments.draftTitle(null), 'Blank title falls back');
        System.assert(DocGenDraftDocuments.isDraftTitle('draft - quote'), 'Any case counts');
        System.assert(DocGenDraftDocuments.isDraftTitle('  DRAFT -Quote'), 'Leading spaces and a missing space count');
        System.assert(!DocGenDraftDocuments.isDraftTitle('Quote DRAFT - 1'), 'Only a leading prefix counts');
        System.assert(!DocGenDraftDocuments.isDraftTitle(null), 'Null is not a draft');
    }

    @IsTest
    static void producesPdfOnlyForRendererTemplates() {
        System.assert(DocGenDraftDocuments.producesPdf('HTML', 'Native', null), 'HTML always renders PDF');
        System.assert(DocGenDraftDocuments.producesPdf('Canvas', null, null), 'Canvas always renders PDF');
        System.assert(DocGenDraftDocuments.producesPdf('Word', 'PDF', null), 'Word with PDF output');
        System.assert(DocGenDraftDocuments.producesPdf('Word', 'Native', 'PDF'), 'Word with PDF override');
        System.assert(!DocGenDraftDocuments.producesPdf('Word', 'Native', null), 'Word to DOCX is not a PDF');
        System.assert(!DocGenDraftDocuments.producesPdf('Word', 'PDF', 'Word'), 'Override to Word wins');
        System.assert(!DocGenDraftDocuments.producesPdf('PDF', 'PDF', null), 'Fillable PDF templates have no overlay');
        System.assert(!DocGenDraftDocuments.producesPdf('PowerPoint', 'PDF', null), 'PowerPoint never');
    }

    // ------------------------------------------------------------ validation

    @IsTest
    static void validateReturnsTheWatermarkFile() {
        System.assertEquals(String.valueOf(draftCvId()), DocGenDraftDocuments.validate(tmpl().Id, null));
    }

    @IsTest
    static void validateRefusesTemplateWithoutOfferDraft() {
        DocGen_Template__c t = tmpl();
        t.Offer_Draft__c = false;
        update t;
        try {
            DocGenDraftDocuments.validate(t.Id, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assert(e.getMessage().contains('does not offer drafts'), e.getMessage());
        }
    }

    @IsTest
    static void validateRefusesNonPdfOutput() {
        DocGen_Template__c t = tmpl();
        t.Type__c = 'Word';
        t.Output_Format__c = 'Native';
        update t;
        try {
            DocGenDraftDocuments.validate(t.Id, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assert(e.getMessage().contains('PDF only'), e.getMessage());
        }
    }

    @IsTest
    static void validateRefusesMissingWatermark() {
        clearSetting();
        try {
            DocGenDraftDocuments.validate(tmpl().Id, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assertEquals(DocGenDraftDocuments.MISSING_WATERMARK_MESSAGE, e.getMessage());
        }
    }

    @IsTest
    static void validateRefusesWatermarkAssetWithoutFile() {
        insert new DocGen_Asset__c(Name = 'Empty', Asset_Key__c = 'empty-asset', Asset_Type__c = 'Image');
        DocGen_Settings__c s = DocGen_Settings__c.getOrgDefaults();
        s.Draft_Watermark_Asset_Key__c = 'empty-asset';
        upsert s;
        try {
            DocGenDraftDocuments.validate(tmpl().Id, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assertEquals(DocGenDraftDocuments.MISSING_WATERMARK_MESSAGE, e.getMessage());
        }
    }

    @IsTest
    static void validateRefusesNullAndUnknownTemplate() {
        try {
            DocGenDraftDocuments.validate(null, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assert(e.getMessage().contains('template is required'), e.getMessage());
        }
        Id gone = tmpl().Id;
        delete [SELECT Id FROM DocGen_Template_Version__c WHERE Template__c = :gone];
        delete new DocGen_Template__c(Id = gone);
        try {
            DocGenDraftDocuments.validate(gone, null);
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assert(e.getMessage().contains('not found'), e.getMessage());
        }
    }

    // ------------------------------------------------------------- watermark

    @IsTest
    static void draftWatermarkReplacesTemplateWatermark() {
        DocGen_Template__c t = tmpl();
        ContentVersion own = new ContentVersion(
            Title = 'docgen_watermark_own',
            PathOnClient = 'own.png',
            VersionData = Blob.valueOf('own')
        );
        insert own;
        DocGen_Template_Version__c v = [SELECT Id FROM DocGen_Template_Version__c WHERE Template__c = :t.Id LIMIT 1];
        v.Watermark_Image_CV_Id__c = own.Id;
        update v;

        DocGenService.applyWatermarkOverride(t.Id);
        System.assertEquals(String.valueOf(own.Id), DocGenHtmlRenderer.overrideWatermarkCvId, 'Final keeps its own');

        DocGenDraftDocuments.begin(t.Id, null);
        try {
            DocGenService.applyWatermarkOverride(t.Id);
            System.assertEquals(String.valueOf(draftCvId()), DocGenHtmlRenderer.overrideWatermarkCvId, 'Draft wins');
            String html = DocGenHtmlRenderer.injectAdminWatermarkIntoHtml('<html><body><p>x</p></body></html>');
            System.assert(html.contains('/version/download/' + draftCvId()), 'Overlay uses the draft file: ' + html);
        } finally {
            DocGenDraftDocuments.end();
        }

        System.assert(!DocGenDraftDocuments.isActive(), 'end() stops the draft render');
        DocGenService.applyWatermarkOverride(t.Id);
        System.assertEquals(String.valueOf(own.Id), DocGenHtmlRenderer.overrideWatermarkCvId, 'Back to the template');
    }

    // ------------------------------------------------------------ generation

    @IsTest
    static void generatePdfBlobDraftHasDraftTitle() {
        DocGenDraftDocuments.begin(tmpl().Id, null);
        Map<String, Object> result;
        try {
            result = DocGenService.generatePdfBlob(tmpl().Id, acct().Id);
        } finally {
            DocGenDraftDocuments.end();
        }
        System.assert(((String) result.get('title')).startsWith('DRAFT - '), 'Title: ' + result.get('title'));
        Map<String, Object> fin = DocGenService.generatePdfBlob(tmpl().Id, acct().Id);
        System.assert(!((String) fin.get('title')).startsWith('DRAFT'), 'Final keeps its name: ' + fin.get('title'));
    }

    @IsTest
    static void controllerGeneratePdfDraftDownload() {
        Test.startTest();
        Map<String, Object> result = DocGenController.generatePdf(tmpl().Id, acct().Id, false, null, null, true);
        Test.stopTest();
        System.assert(((String) result.get('title')).startsWith('DRAFT - '), 'Title: ' + result.get('title'));
        System.assert(!DocGenDraftDocuments.isActive(), 'Draft state cleared after the request');
    }

    @IsTest
    static void controllerGeneratePdfDraftSavedToRecord() {
        Test.startTest();
        Map<String, Object> result = DocGenController.generatePdf(tmpl().Id, acct().Id, true, null, null, true);
        Test.stopTest();
        Id docId = (Id) result.get('contentDocumentId');
        ContentDocument d = [SELECT Title FROM ContentDocument WHERE Id = :docId];
        System.assert(d.Title.startsWith('DRAFT - '), 'Saved title: ' + d.Title);
    }

    @IsTest
    static void controllerGeneratePdfDraftWithoutWatermarkFails() {
        clearSetting();
        try {
            DocGenController.generatePdf(tmpl().Id, acct().Id, false, null, null, true);
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('Set a draft watermark'), e.getMessage());
        }
        System.assertEquals(0, [SELECT COUNT() FROM ContentVersion WHERE Title LIKE 'DRAFT - %'], 'Nothing saved');
    }

    @IsTest
    static void asyncDraftSavesDraftFile() {
        Test.startTest();
        Id jobId = DocGenController.generatePdfAsync(tmpl().Id, acct().Id, true);
        Test.stopTest();
        System.assertNotEquals(null, jobId);
        Id accountId = acct().Id;
        List<ContentVersion> saved = [
            SELECT Title
            FROM ContentVersion
            WHERE FirstPublishLocationId = :accountId AND FileExtension = 'pdf'
        ];
        System.assertEquals(1, saved.size(), 'One PDF saved');
        System.assert(saved[0].Title.startsWith('DRAFT - '), 'Saved title: ' + saved[0].Title);
    }

    @IsTest
    static void asyncDraftWithoutWatermarkFailsBeforeQueueing() {
        clearSetting();
        try {
            DocGenController.generatePdfAsync(tmpl().Id, acct().Id, true);
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('Set a draft watermark'), e.getMessage());
        }
        System.assertEquals(0, Limits.getQueueableJobs(), 'Nothing queued');
    }

    @IsTest
    static void asyncFinalKeepsNormalName() {
        Test.startTest();
        DocGenController.generatePdfAsync(tmpl().Id, acct().Id, false);
        Test.stopTest();
        Id accountId = acct().Id;
        ContentVersion saved = [SELECT Title FROM ContentVersion WHERE FirstPublishLocationId = :accountId LIMIT 1];
        System.assert(!saved.Title.startsWith('DRAFT'), 'Final title: ' + saved.Title);
    }

    // ------------------------------------------------------------ Flow action

    @IsTest
    static void flowActionDraft() {
        DocGenFlowAction.Request req = new DocGenFlowAction.Request();
        req.templateId = tmpl().Id;
        req.recordId = acct().Id;
        req.saveToRecord = true;
        req.isDraft = true;
        req.documentTitle = 'Quote Q-1';
        Test.startTest();
        List<DocGenFlowAction.Response> res = DocGenFlowAction.generateDocument(
            new List<DocGenFlowAction.Request>{ req }
        );
        Test.stopTest();
        System.assertEquals(true, res[0].success, 'Error: ' + res[0].errorMessage);
        ContentDocument d = [SELECT Title FROM ContentDocument WHERE Id = :res[0].contentDocumentId];
        System.assertEquals('DRAFT - Quote Q-1', d.Title);
        System.assert(!DocGenDraftDocuments.isActive(), 'Draft state cleared');
    }

    @IsTest
    static void flowActionDraftFromJsonWithoutRecord() {
        DocGenFlowAction.Request req = new DocGenFlowAction.Request();
        req.templateId = tmpl().Id;
        req.jsonData = '{"Name":"Json Co","Industry":"Energy"}';
        req.isDraft = true;
        req.documentTitle = 'Json Quote';
        List<DocGenFlowAction.Response> res = DocGenFlowAction.generateDocument(
            new List<DocGenFlowAction.Request>{ req }
        );
        System.assertEquals(true, res[0].success, 'Error: ' + res[0].errorMessage);
        ContentDocument d = [SELECT Title FROM ContentDocument WHERE Id = :res[0].contentDocumentId];
        System.assertEquals('DRAFT - Json Quote', d.Title);
    }

    @IsTest
    static void flowActionDraftWithoutWatermarkFailsAndFinalStillWorks() {
        clearSetting();
        DocGenFlowAction.Request draft = new DocGenFlowAction.Request();
        draft.templateId = tmpl().Id;
        draft.recordId = acct().Id;
        draft.isDraft = true;
        DocGenFlowAction.Request fin = new DocGenFlowAction.Request();
        fin.templateId = tmpl().Id;
        fin.recordId = acct().Id;
        List<DocGenFlowAction.Response> res = DocGenFlowAction.generateDocument(
            new List<DocGenFlowAction.Request>{ draft, fin }
        );
        System.assertEquals(false, res[0].success, 'Draft without a watermark fails');
        System.assertEquals(DocGenDraftDocuments.MISSING_WATERMARK_MESSAGE, res[0].errorMessage);
        System.assertEquals(true, res[1].success, 'A final in the same batch is unaffected: ' + res[1].errorMessage);
        ContentDocument d = [SELECT Title FROM ContentDocument WHERE Id = :res[1].contentDocumentId];
        System.assert(!d.Title.startsWith('DRAFT'), 'Final title: ' + d.Title);
    }

    // ----------------------------------------------------------- e-sign guard

    private static Id recordPdf(Id recordId, String title) {
        ContentVersion cv = new ContentVersion(
            Title = title,
            PathOnClient = title + '.pdf',
            VersionData = Blob.valueOf('%PDF-1.4 test'),
            FirstPublishLocationId = recordId
        );
        insert cv;
        return cv.Id;
    }

    @IsTest
    static void signaturePickerHidesDrafts() {
        Id accountId = acct().Id;
        recordPdf(accountId, 'DRAFT - Quote 7');
        recordPdf(accountId, 'Quote 7');
        List<Map<String, Object>> files = DocGenSignatureSenderController.getAttachableRecordPdfs(accountId);
        System.assertEquals(1, files.size(), 'Only the final is offered: ' + files);
        System.assertEquals('Quote 7', files[0].get('title'));
    }

    @IsTest
    static void signatureSendRefusesDrafts() {
        Id accountId = acct().Id;
        Id draftId = recordPdf(accountId, 'DRAFT - Quote 8');
        try {
            DocGenSignatureAttachments.resolveForSend(accountId, new List<String>{ draftId }, 'After');
            System.assert(false, 'Expected DocGenException');
        } catch (DocGenException e) {
            System.assert(e.getMessage().contains('is a draft'), e.getMessage());
        }
        Id finalId = recordPdf(accountId, 'Quote 8');
        List<DocGenSignatureAttachments.AttachmentSpec> specs = DocGenSignatureAttachments.resolveForSend(
            accountId,
            new List<String>{ finalId },
            'After'
        );
        System.assertEquals(1, specs.size(), 'A final attaches');
    }

    // --------------------------------------------------------------- settings

    @IsTest
    static void settingListsImageAssetsAndCurrentKey() {
        insert new DocGen_Asset__c(Name = 'Logo', Asset_Key__c = 'logo', Asset_Type__c = 'Image');
        Map<String, Object> setting = DocGenDraftDocuments.getDraftWatermarkSetting();
        System.assertEquals(ASSET_KEY, setting.get('assetKey'));
        System.assertEquals(true, setting.get('hasFile'));
        List<Map<String, String>> options = (List<Map<String, String>>) setting.get('options');
        System.assertEquals(2, options.size(), 'Both image assets listed: ' + options);
    }

    @IsTest
    static void saveSettingValidatesAndClears() {
        try {
            DocGenDraftDocuments.saveDraftWatermarkAssetKey('no-such-asset');
            System.assert(false, 'Expected AuraHandledException');
        } catch (AuraHandledException e) {
            System.assert(e.getMessage().contains('no-such-asset'), e.getMessage());
        }
        DocGenDraftDocuments.saveDraftWatermarkAssetKey('  ');
        System.assertEquals(null, DocGen_Settings__c.getOrgDefaults().Draft_Watermark_Asset_Key__c, 'Cleared');
        DocGenDraftDocuments.saveDraftWatermarkAssetKey(ASSET_KEY);
        System.assertEquals(ASSET_KEY, DocGen_Settings__c.getOrgDefaults().Draft_Watermark_Asset_Key__c, 'Saved');
    }

    // ------------------------------------------------- template save/export

    @IsTest
    static void templateSaveAndExportCarryOfferDraft() {
        DocGen_Template__c t = tmpl();
        DocGenController.saveTemplate(
            new Map<String, Object>{
                'Id' => t.Id,
                'Base_Object_API__c' => 'Account',
                'Type__c' => 'HTML',
                'Offer_Draft__c' => false
            },
            false,
            null
        );
        System.assertEquals(false, [SELECT Offer_Draft__c FROM DocGen_Template__c WHERE Id = :t.Id].Offer_Draft__c);
        DocGenController.saveTemplate(
            new Map<String, Object>{
                'Id' => t.Id,
                'Base_Object_API__c' => 'Account',
                'Type__c' => 'HTML',
                'Offer_Draft__c' => true
            },
            false,
            null
        );
        System.assertEquals(true, [SELECT Offer_Draft__c FROM DocGen_Template__c WHERE Id = :t.Id].Offer_Draft__c);
        String exported = DocGenController.exportTemplate(t.Id);
        System.assert(exported.contains('Offer_Draft__c'), 'Export carries the flag');
    }
}
