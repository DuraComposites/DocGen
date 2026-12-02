// Modified by Dura Composites Ltd.
import { LightningElement, api, wire, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getSignerRolePicklistValues from '@salesforce/apex/DocGenSignatureSenderController.getSignerRolePicklistValues';
import createGuidedPdfSignatureRequestV2 from '@salesforce/apex/DocGenSignatureSenderController.createGuidedPdfSignatureRequestV2';
import getAttachableRecordPdfs from '@salesforce/apex/DocGenSignatureSenderController.getAttachableRecordPdfs';
import markSignerVerifiedInPerson from '@salesforce/apex/DocGenSignatureSenderController.markSignerVerifiedInPerson';
import createPacketSignerRequest from '@salesforce/apex/DocGenSignatureSenderController.createPacketSignerRequestWithTitle';
import getContactInfo from '@salesforce/apex/DocGenSignatureSenderController.getContactInfo';
import getPendingSignatureRequests from '@salesforce/apex/DocGenSignatureSenderController.getPendingSignatureRequests';
import getDocGenTemplates from '@salesforce/apex/DocGenSignatureSenderController.getDocGenTemplatesForRecord';
import getTemplateSignaturePlacements from '@salesforce/apex/DocGenSignatureSenderController.getTemplateSignaturePlacements';
import getDocumentPreviewPdfBase64 from '@salesforce/apex/DocGenSignatureSenderController.getDocumentPreviewPdfBase64';
import resendSignatureRequest from '@salesforce/apex/DocGenSignatureSenderController.resendSignatureRequest';
import cancelSignatureRequest from '@salesforce/apex/DocGenSignatureSenderController.cancelSignatureRequest';
import getSendDefaults from '@salesforce/apex/DocGenSignatureReminderRules.getSendDefaults';

let signerIdCounter = 0;
let templateIdCounter = 0;

// Dura #25 — defaults for a new recipient row: signs; a copy hears on send unless changed.
function newRecipientFields() {
    return { recipientType: 'Signer', copyWhen: 'On_Send' };
}

function copyLabel(copyWhen) {
    return copyWhen === 'On_Completion' ? 'Copy · gets the signed PDF when complete' : 'Copy · view link sent now';
}

function isCopyRow(s) {
    return s.recipientType === 'Copy';
}

/**
 * Dura: one row as the template shows it. templateRoles are the roles in the selected
 * templates' signature tags. With tags, a signer picks one of them (each role once: the
 * ones other signers hold are left out). Without tags the role is a free-text label.
 * A copy has no role.
 */
function decorateRecipient(s, templateRoles, signers) {
    const isCopy = isCopyRow(s);
    const tagged = templateRoles.length > 0;
    const heldByOthers = new Set(
        signers.filter((o) => o.id !== s.id && !isCopyRow(o) && o.roleName).map((o) => o.roleName)
    );
    return {
        ...s,
        isCopy,
        isSigner: !isCopy,
        showRolePicker: !isCopy && tagged,
        showRoleText: !isCopy && !tagged,
        previewBadge: isCopy ? 'Copy' : s.roleName || 'Signer',
        roleOptions: templateRoles.filter((r) => !heldByOthers.has(r)).map((r) => ({ label: r, value: r })),
        // Every role already has a signer: say so instead of an empty list.
        noRoleLeft: !isCopy && tagged && !s.roleName && templateRoles.every((r) => heldByOthers.has(r)),
        typeGroupName: 'recipient-type-' + s.id,
        whenGroupName: 'copy-when-' + s.id
    };
}

function signerResultsToast(results) {
    const list = results || [];
    const copies = list.filter((r) => r.recipientType === 'Copy').length;
    const signers = list.length - copies;
    let text = 'Signature links generated for ' + signers + ' signer(s).';
    if (copies > 0) {
        text += ' ' + copies + ' copy recipient(s) added.';
    }
    return text;
}

export default class DocGenTemplateSignatureSender extends NavigationMixin(LightningElement) {
    @api recordId;

    @track isLoading = true;
    @track error;

    // All available templates
    @track docGenTemplateOptions = [];

    // Selected templates (packet support)
    @track selectedTemplates = []; // [{id, templateId, name, placements, placementSummary, docNumber}]

    // Role picklist
    @track roleOptions = [];

    // Aggregated placements from all selected templates
    @track detectedPlacements = [];

    // Signing order
    @track signingOrder = 'Parallel';
    @track documentTitleFormat = '';
    @track emailMessage = ''; // #193 — optional send-time custom message
    @track emailSubject = ''; // #193 — optional send-time custom subject
    // #verification — per-send overrides ('Inherit' falls back to template/org default)
    @track verificationOverride = 'Inherit';
    @track prefillOverride = 'Inherit';
    // Dura: link expiry date and reminder schedule. Until the sender changes them they follow the
    // selected template's defaults (then the org's); see the schedule getters below.
    @track expiresOn = null;
    @track reminderMode = null;
    @track reminderEveryDays = null;
    @track remindersUntil = null;
    _expiryTouched = false;
    _remindersTouched = false;
    @track sendDefaults = { expiryDays: 2, remindersOn: false, maxDays: 365 };

    // Signers
    @track signers = [];

    // Results
    @track signerResults;

    // Preview modal
    @track showPreviewModal = false;
    @track previewDocuments = [];
    @track previewLoading = false;
    @track previewStatus = '';

    // #412 — existing PDFs on the record (e.g. engineering drawings) shown to signers
    // alongside the template. Single-template sends only.
    @track attachablePdfs = [];
    @track selectedAttachmentIds = [];
    @track attachmentPosition = 'Before';

    // Previous requests
    @track previousRequests = [];
    @track showPreviousRequests = false;

    @wire(getSignerRolePicklistValues)
    wiredRoles({ error, data }) {
        if (data) {
            this.roleOptions = data.map((entry) => ({
                label: entry.label,
                value: entry.value
            }));
        } else if (error) {
            // Role picklist unavailable
        }
        this._checkInitialLoad();
    }

    @wire(getDocGenTemplates, { relatedRecordId: '$recordId' })
    wiredDocGenTemplates({ error, data }) {
        if (data) {
            this.docGenTemplateOptions = data.map((t) => ({
                label: t.Name,
                value: t.Id,
                // #208 — namespace-aware read: prefixed in subscriber orgs, bare in dev.
                defaultMessage: t.Default_Email_Message__c || t.duracomp__Default_Email_Message__c || '',
                // #412 — Off (default) / Optional / Required; same namespace-aware read.
                attachedDocuments: t.Attached_Documents__c || t.duracomp__Attached_Documents__c || 'Off',
                // Dura: expiry and reminder defaults (0 is a real value, so not ||).
                expiryDays: this._templateNumber(t, 'Signature_Expiry_Days__c'),
                remindEvery: this._templateNumber(t, 'Signature_Reminder_Every_Days__c'),
                remindFor: this._templateNumber(t, 'Signature_Reminder_For_Days__c')
            }));
        } else if (error) {
            this.docGenTemplateOptions = [];
        }
        this._checkInitialLoad();
    }

    @wire(getSendDefaults)
    wiredSendDefaults({ data }) {
        if (data) {
            this.sendDefaults = { ...this.sendDefaults, ...data };
        }
    }

    _templateNumber(t, field) {
        const v = t[field] !== undefined ? t[field] : t['duracomp__' + field];
        return v === undefined || v === null ? null : Number(v);
    }

    _wireCallsReturned = 0;
    _checkInitialLoad() {
        this._wireCallsReturned++;
        if (this._wireCallsReturned >= 2) {
            this.isLoading = false;
            if (this.signers.length === 0) {
                this.handleAddSigner();
            }
        }
    }

    connectedCallback() {
        this.loadAttachablePdfs();
    }

    async loadAttachablePdfs() {
        if (!this.recordId) return;
        try {
            this.attachablePdfs = (await getAttachableRecordPdfs({ recordId: this.recordId })) || [];
        } catch (_err) {
            this.attachablePdfs = []; // the picker simply doesn't show
        }
    }

    disconnectedCallback() {
        this._revokePreviewUrls();
    }

    // --- Computed Properties ---

    get hasSelectedTemplates() {
        return this.selectedTemplates.length > 0;
    }

    get isPacketMode() {
        return this.selectedTemplates.length > 1;
    }

    get isGenerateDisabled() {
        if (this.selectedTemplates.length === 0 || this.signers.length === 0) return true;
        if (this.attachmentsRequired && !this.hasSelectedAttachments) return true; // #412
        if (this.scheduleInvalid) return true; // Dura: expiry or reminder dates out of range
        // Dura #25: someone has to sign; a copy needs no role.
        if (!this.signers.some((s) => !isCopyRow(s))) return true;
        // Dura: with role tags, every signer holds a role and every role has a signer.
        if (this.templateRoles.length > 0) {
            if (this.missingRoles.length > 0) return true;
            if (this.signers.some((s) => !isCopyRow(s) && !this.templateRoles.includes(s.roleName))) return true;
        }
        return this.signers.some((s) => !s.signerName || !s.signerEmail);
    }

    get isRemoveDisabled() {
        return this.signers.length <= 1;
    }

    /**
     * Role suggestion pills — derived ONLY from the roles that actually appear in
     * the selected template(s)' signature tags. The earlier UI also surfaced the
     * curated Role_Name__c picklist values, but that produced an overwhelming row
     * of generic suggestions ("Buyer", "Seller", "Witness", ...) that rarely
     * matched the doc the admin was about to send. Keeping the pills tied to the
     * document means: if the template defines roles, you get them; otherwise the
     * row stays empty and the free-text role field is the only input.
     */
    get roleSuggestions() {
        const seen = new Set();
        const merged = [];
        for (const p of this.detectedPlacements || []) {
            if (p.role && !seen.has(p.role)) {
                seen.add(p.role);
                merged.push({ label: p.role, value: p.role, title: 'From template tag' });
            }
        }
        return merged;
    }

    get previousRequestsLabel() {
        return this.showPreviousRequests ? 'Hide Previous Requests' : 'Show Previous Requests';
    }

    get hasPreviousRequests() {
        return this.previousRequests.length > 0;
    }

    get hasDetectedPlacements() {
        return this.detectedPlacements.length > 0;
    }

    get availableTemplateOptions() {
        // Filter out already-selected templates
        const selectedIds = new Set(this.selectedTemplates.map((t) => t.templateId));
        return this.docGenTemplateOptions.filter((t) => !selectedIds.has(t.value));
    }

    /**
     * Builds a summary of placements per role across all templates.
     */
    get placementSummaryByRole() {
        if (!this.detectedPlacements || this.detectedPlacements.length === 0) return [];
        const roleMap = {};
        for (const p of this.detectedPlacements) {
            if (!roleMap[p.role]) roleMap[p.role] = { Full: 0, Initials: 0, Date: 0, DatePick: 0 };
            roleMap[p.role][p.placementType] = (roleMap[p.role][p.placementType] || 0) + 1;
        }
        const result = [];
        for (const role of Object.keys(roleMap)) {
            const c = roleMap[role];
            const parts = [];
            if (c.Full > 0) parts.push(c.Full + ' signature' + (c.Full > 1 ? 's' : ''));
            if (c.Initials > 0) parts.push(c.Initials + ' initial' + (c.Initials > 1 ? 's' : ''));
            if (c.Date > 0) parts.push(c.Date + ' date' + (c.Date > 1 ? 's' : ''));
            if (c.DatePick > 0) parts.push(c.DatePick + ' date picker' + (c.DatePick > 1 ? 's' : ''));
            result.push({ role, summary: parts.join(', ') || '1 signature' });
        }
        return result;
    }

    // Dura #25: results with a stable key and the copy flags (a copy told only on completion
    // has no link to show or copy).
    get signerResultRows() {
        return (this.signerResults || []).map((r, i) => ({
            ...r,
            key: r.signerId || 'result-' + i,
            hasLink: !!r.signerUrl,
            isCopy: r.recipientType === 'Copy',
            copyLabel: r.recipientType === 'Copy' ? copyLabel(r.copyWhen) : null,
            canVerifyInPerson: r.recipientType !== 'Copy' && !!r.signerUrl
        }));
    }

    get generateButtonLabel() {
        return this.isPacketMode ? 'Generate Packet Signature Links' : 'Generate Signature Links';
    }

    get signingOrderOptions() {
        return [
            { label: 'All at once (parallel)', value: 'Parallel' },
            { label: 'One at a time (sequential)', value: 'Sequential' }
        ];
    }

    // --- #412 attached documents ---

    get attachmentOptions() {
        return this.attachablePdfs
            .filter((f) => !f.tooLarge)
            .map((f) => ({
                label: [f.title, f.versionNumber ? 'v' + f.versionNumber : null, this._formatBytes(f.size)]
                    .filter(Boolean)
                    .join(' · '),
                value: f.contentDocumentId
            }));
    }

    // #412 — the selected template decides: Off hides the picker entirely (current users see
    // no change); Optional and Required show it; Required also blocks sending with none ticked.
    get attachedDocumentsMode() {
        if (!this.isSingleTemplate) return 'Off';
        const option = this.docGenTemplateOptions.find((o) => o.value === this.selectedTemplates[0].templateId);
        return (option && option.attachedDocuments) || 'Off';
    }

    get showAttachmentPicker() {
        return this.attachedDocumentsMode !== 'Off';
    }

    get attachmentsRequired() {
        return this.attachedDocumentsMode === 'Required';
    }

    get noAttachablePdfs() {
        return this.attachmentOptions.length === 0;
    }

    get attachmentPickerHeading() {
        return this.attachmentsRequired ? 'Attach PDFs from this record' : 'Attach PDFs from this record (optional)';
    }

    get oversizeAttachmentNote() {
        const n = this.attachablePdfs.filter((f) => f.tooLarge).length;
        if (!n) return null;
        // The per-file limit is set in Signature Settings; the server reports it with each file.
        const maxBytes = this.attachablePdfs[0].maxBytes;
        const limit = maxBytes ? 'over ' + Math.round(maxBytes / (1024 * 1024)) + ' MB' : 'over the size limit';
        return n === 1
            ? '1 PDF on this record is ' + limit + ' and cannot be attached.'
            : n + ' PDFs on this record are ' + limit + ' and cannot be attached.';
    }

    get hasSelectedAttachments() {
        return this.selectedAttachmentIds.length > 0;
    }

    get selectAllAttachmentsLabel() {
        return this.selectedAttachmentIds.length === this.attachmentOptions.length ? 'Clear all' : 'Select all';
    }

    get attachmentPositionOptions() {
        return [
            { label: 'Before the template', value: 'Before' },
            { label: 'After the template', value: 'After' }
        ];
    }

    // The ticked files in picker order: what the preview lists and what the send carries, so
    // the two always agree.
    get orderedSelectedAttachments() {
        if (!this.showAttachmentPicker || !this.hasSelectedAttachments) return [];
        const selected = new Set(this.selectedAttachmentIds);
        return this.attachablePdfs.filter((f) => !f.tooLarge && selected.has(f.contentDocumentId));
    }

    get previewAttachments() {
        return this.orderedSelectedAttachments.map((f, i) => ({
            id: f.contentDocumentId,
            label: i + 1 + '. ' + f.title,
            meta: [f.versionNumber ? 'v' + f.versionNumber : null, this._formatBytes(f.size)]
                .filter(Boolean)
                .join(' · ')
        }));
    }

    get hasPreviewAttachments() {
        return this.previewAttachments.length > 0;
    }

    get previewAttachmentsHeading() {
        return 'Attached Documents (' + this.previewAttachments.length + ')';
    }

    get previewAttachmentsPlacement() {
        return this.attachmentPosition === 'After'
            ? 'Shown to signers after the template.'
            : 'Shown to signers before the template.';
    }

    // Salesforce's own file viewer pages through every ticked PDF, at any size.
    handleViewAttachedFiles() {
        const ids = this.previewAttachments.map((a) => a.id);
        if (!ids.length) return;
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: { pageName: 'filePreview' },
            state: { recordIds: ids.join(','), selectedRecordId: ids[0] }
        });
    }

    handleAttachmentsChange(event) {
        this.selectedAttachmentIds = [...event.detail.value];
    }

    handleToggleAllAttachments() {
        const all = this.attachmentOptions.map((o) => o.value);
        this.selectedAttachmentIds = this.selectedAttachmentIds.length === all.length ? [] : all;
    }

    handleAttachmentPositionChange(event) {
        this.attachmentPosition = event.detail.value;
    }

    _formatBytes(n) {
        if (!n) return null;
        if (n < 1024 * 1024) return Math.max(1, Math.round(n / 1024)) + ' KB';
        return (n / (1024 * 1024)).toFixed(1) + ' MB';
    }

    handleSigningOrderChange(event) {
        this.signingOrder = event.detail.value;
    }

    // #verification — per-send controls (single-template path)
    get isSingleTemplate() {
        return this.selectedTemplates && this.selectedTemplates.length === 1;
    }

    get verificationOptions() {
        return [
            { label: 'Default (template / org setting)', value: 'Inherit' },
            { label: 'Require email verification', value: 'Required' },
            { label: 'No verification', value: 'Off' }
        ];
    }

    get prefillOptions() {
        return [
            { label: 'Default (template / org setting)', value: 'Inherit' },
            { label: 'Auto-send code to known email', value: 'Yes' },
            { label: 'Signer types their email', value: 'No' }
        ];
    }

    // Map the tri-state pickers to nullable booleans (null = inherit).
    get requireVerificationValue() {
        if (this.verificationOverride === 'Required') return true;
        if (this.verificationOverride === 'Off') return false;
        return null;
    }
    get prefillValue() {
        if (this.prefillOverride === 'Yes') return true;
        if (this.prefillOverride === 'No') return false;
        return null;
    }

    handleVerificationOverrideChange(event) {
        this.verificationOverride = event.detail.value;
    }
    handlePrefillOverrideChange(event) {
        this.prefillOverride = event.detail.value;
    }

    handleDocumentTitleChange(event) {
        this.documentTitleFormat = event.detail.value || '';
    }

    // #193 — the send-time custom message is offered only for single-template
    // sends (the guided path that threads it through); packets use defaults.
    // (isSingleTemplate getter is defined above, shared with the #verification controls.)
    handleEmailMessageChange(event) {
        this.emailMessage = event.detail.value || '';
        // #208 — once the sender types (or clears) the message, stop auto-filling
        // template defaults for this send.
        this._messageTouched = true;
    }

    handleEmailSubjectChange(event) {
        this.emailSubject = event.detail.value || '';
    }

    // --- Dura: link expiry and reminders (single-template path) ---

    get _scheduleTemplate() {
        if (!this.isSingleTemplate) return null;
        return this.docGenTemplateOptions.find((o) => o.value === this.selectedTemplates[0].templateId) || null;
    }

    _isoInDays(days) {
        const d = new Date();
        d.setDate(d.getDate() + days);
        const pad = (n) => String(n).padStart(2, '0');
        return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
    }

    get todayIso() {
        return this._isoInDays(0);
    }

    get maxDateIso() {
        return this._isoInDays(this.sendDefaults.maxDays || 365);
    }

    get expiresOnValue() {
        if (this._expiryTouched) return this.expiresOn;
        const t = this._scheduleTemplate;
        const days = t && t.expiryDays > 0 ? t.expiryDays : this.sendDefaults.expiryDays;
        return this._isoInDays(days || 2);
    }

    get reminderModeValue() {
        if (this._remindersTouched) return this.reminderMode;
        const t = this._scheduleTemplate;
        if (!t || t.remindEvery === null) return 'ORG';
        return t.remindEvery > 0 ? 'EVERY' : 'NONE';
    }

    get reminderEveryValue() {
        if (this._remindersTouched) return this.reminderEveryDays;
        const t = this._scheduleTemplate;
        return t && t.remindEvery > 0 ? t.remindEvery : 2;
    }

    get remindersUntilValue() {
        if (this._remindersTouched) return this.remindersUntil;
        const t = this._scheduleTemplate;
        return t && t.remindEvery > 0 && t.remindFor > 0 ? this._isoInDays(t.remindFor) : null;
    }

    get isReminderEvery() {
        return this.reminderModeValue === 'EVERY';
    }

    get reminderModeOptions() {
        return [
            { label: 'Every few days', value: 'EVERY' },
            { label: 'Standard schedule (Signature Settings)', value: 'ORG' },
            { label: 'No reminders', value: 'NONE' }
        ];
    }

    get reminderSummary() {
        const mode = this.reminderModeValue;
        if (mode === 'NONE') return 'No reminders will be sent.';
        if (!this.sendDefaults.remindersOn) {
            return 'Reminders are switched off in Signature Settings, so none will be sent.';
        }
        if (mode === 'ORG') return 'Reminders follow the standard schedule in Signature Settings.';
        const every = parseInt(this.reminderEveryValue, 10) || 1;
        const until = this.remindersUntilValue;
        return (
            'Anyone who has not signed gets a reminder every ' +
            (every === 1 ? 'day' : every + ' days') +
            (until ? ' until ' + this._shortDate(until) + '.' : ' until the link expires.')
        );
    }

    _shortDate(iso) {
        const [y, m, d] = iso.split('-').map((n) => parseInt(n, 10));
        return new Date(y, m - 1, d).toLocaleDateString(undefined, { day: 'numeric', month: 'short' });
    }

    _takeReminderValues() {
        if (this._remindersTouched) return;
        this.reminderMode = this.reminderModeValue;
        this.reminderEveryDays = this.reminderEveryValue;
        this.remindersUntil = this.remindersUntilValue;
        this._remindersTouched = true;
    }

    handleExpiresOnChange(event) {
        this.expiresOn = event.detail.value || null;
        this._expiryTouched = true;
    }

    handleReminderModeChange(event) {
        this._takeReminderValues();
        this.reminderMode = event.detail.value;
    }

    handleReminderEveryChange(event) {
        this._takeReminderValues();
        this.reminderEveryDays = event.detail.value;
    }

    handleRemindersUntilChange(event) {
        this._takeReminderValues();
        this.remindersUntil = event.detail.value || null;
    }

    get scheduleInvalid() {
        if (!this.isSingleTemplate) return false;
        const today = this.todayIso;
        const exp = this.expiresOnValue;
        if (!exp || exp < today || exp > this.maxDateIso) return true;
        if (this.isReminderEvery) {
            const every = parseInt(this.reminderEveryValue, 10);
            if (!(every >= 1 && every <= 365)) return true;
            const until = this.remindersUntilValue;
            if (until && until < today) return true;
        }
        return false;
    }

    // --- Template Selection ---

    // Synchronous in-flight tracker. selectedTemplates is only appended AFTER an
    // awaited Apex call resolves, so a synchronous .some() check on it can't catch
    // multiple pending picks for the same templateId. This Set is mutated before
    // the await and cleared in finally, giving us a single source of truth for
    // "is this id already being processed".
    _pendingTemplateIds = new Set();

    async handleTemplateSelected(event) {
        const templateId = event.detail.value;
        if (!templateId) return;

        // Guard against three races:
        //   1. Same id already confirmed in selectedTemplates.
        //   2. Same id with an in-flight getTemplateSignaturePlacements await.
        //   3. Two rapid clicks on different ids — handled because each gets its
        //      own pending entry and runs through independently.
        if (
            this._pendingTemplateIds.has(templateId) ||
            this.selectedTemplates.some((t) => t.templateId === templateId)
        ) {
            return;
        }
        this._pendingTemplateIds.add(templateId);

        try {
            const opt = this.docGenTemplateOptions.find((t) => t.value === templateId);
            if (!opt) return;

            // #208 — pre-fill the send-time message with the template's default so
            // the sender sees exactly what will go out. Only when they haven't
            // typed their own text, and only for the first selected template.
            if (
                !this._messageTouched &&
                !this.emailMessage &&
                this.selectedTemplates.length === 0 &&
                opt.defaultMessage
            ) {
                this.emailMessage = opt.defaultMessage;
            }

            // Scan template for placements
            let placements = [];
            try {
                placements = await getTemplateSignaturePlacements({ templateId });
            } catch (_err) {
                // Template may not have signature tags
            }

            // Build placement summary string
            const counts = { Full: 0, Initials: 0, Date: 0, DatePick: 0 };
            for (const p of placements || []) {
                counts[p.placementType] = (counts[p.placementType] || 0) + 1;
            }
            const parts = [];
            if (counts.Full > 0) parts.push(counts.Full + ' signature' + (counts.Full > 1 ? 's' : ''));
            if (counts.Initials > 0) parts.push(counts.Initials + ' initial' + (counts.Initials > 1 ? 's' : ''));
            if (counts.Date > 0) parts.push(counts.Date + ' date' + (counts.Date > 1 ? 's' : ''));
            if (counts.DatePick > 0) parts.push(counts.DatePick + ' date picker' + (counts.DatePick > 1 ? 's' : ''));
            const placementSummary = parts.length > 0 ? parts.join(', ') : 'No signature placements detected';

            // Re-check selectedTemplates after the await — defense-in-depth in case
            // some other code path appended this id while we were awaiting.
            if (this.selectedTemplates.some((t) => t.templateId === templateId)) {
                return;
            }

            this.selectedTemplates = [
                ...this.selectedTemplates,
                {
                    id: ++templateIdCounter,
                    templateId,
                    name: opt.label,
                    placements: placements || [],
                    placementSummary,
                    docNumber: this.selectedTemplates.length + 1
                }
            ];

            this._refreshAggregatedPlacements();
        } finally {
            this._pendingTemplateIds.delete(templateId);
        }
    }

    handleRemoveTemplate(event) {
        const idx = parseInt(event.currentTarget.dataset.index, 10);
        this.selectedTemplates = this.selectedTemplates.filter((_, i) => i !== idx);
        this._refreshAggregatedPlacements();
        // #208 — an auto-filled (never-touched) message belongs to the removed
        // template; clear it so the next selection can pre-fill its own default.
        if (!this._messageTouched && this.selectedTemplates.length === 0) {
            this.emailMessage = '';
        }
    }

    handleMoveTemplateUp(event) {
        const idx = parseInt(event.currentTarget.dataset.index, 10);
        if (idx <= 0) return;
        const arr = [...this.selectedTemplates];
        [arr[idx - 1], arr[idx]] = [arr[idx], arr[idx - 1]];
        this.selectedTemplates = arr;
    }

    handleMoveTemplateDown(event) {
        const idx = parseInt(event.currentTarget.dataset.index, 10);
        if (idx >= this.selectedTemplates.length - 1) return;
        const arr = [...this.selectedTemplates];
        [arr[idx], arr[idx + 1]] = [arr[idx + 1], arr[idx]];
        this.selectedTemplates = arr;
    }

    _refreshAggregatedPlacements() {
        // Renumber documents
        this.selectedTemplates = this.selectedTemplates.map((t, i) => ({
            ...t,
            docNumber: i + 1
        }));

        // Merge all template placements and auto-populate signers
        const all = [];
        for (const t of this.selectedTemplates) {
            for (const p of t.placements) {
                all.push(p);
            }
        }
        this.detectedPlacements = all;

        // Extract unique roles
        const uniqueRoles = [];
        for (const p of all) {
            if (!uniqueRoles.includes(p.role)) uniqueRoles.push(p.role);
        }

        if (uniqueRoles.length > 0) {
            // Preserve existing signer data for roles that already have entries
            const existingByRole = {};
            for (const s of this.signers) {
                if (s.roleName && !isCopyRow(s)) existingByRole[s.roleName] = s;
            }

            const roleRows = uniqueRoles.map((roleName) => {
                if (existingByRole[roleName]) return existingByRole[roleName];
                return {
                    id: ++signerIdCounter,
                    roleName,
                    contactId: '',
                    signerName: '',
                    signerEmail: '',
                    ...newRecipientFields()
                };
            });
            // Dura #25: copies have no role, so keep them as they are, after the signers.
            this.signers = [...roleRows, ...this.signers.filter((s) => isCopyRow(s))];
        }
    }

    // --- Preview Modal ---

    async handleShowPreview() {
        this.showPreviewModal = true;
        this.previewLoading = true;
        this.previewStatus = 'Generating paginated PDF preview...';
        this._revokePreviewUrls();
        this.previewDocuments = [];

        const runId = (this._previewRunId || 0) + 1;
        this._previewRunId = runId;

        // Keep this independent of the Apex promise chain. If an Aura/LWC action
        // stalls and never resolves or rejects, the modal still exits loading
        // state and gives the sender something actionable.
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        const timeoutId = setTimeout(() => {
            if (this._previewRunId !== runId || !this.previewLoading) {
                return;
            }
            this.previewDocuments = [
                {
                    id: 'timeout',
                    name: 'Preview',
                    url: '',
                    error: 'Preview generation is still running after 45 seconds. Close this preview and try again.'
                }
            ];
            this.previewStatus = '';
            this.previewLoading = false;
        }, 45000);

        try {
            const docs = [];
            for (let i = 0; i < this.selectedTemplates.length; i++) {
                if (this._previewRunId !== runId) {
                    return;
                }
                const tmpl = this.selectedTemplates[i];
                const label =
                    this.selectedTemplates.length > 1
                        ? 'Document ' + (i + 1) + ' of ' + this.selectedTemplates.length + ': ' + tmpl.name
                        : tmpl.name;
                try {
                    this.previewStatus = 'Rendering ' + label + '...';
                    const pdfBase64 = await getDocumentPreviewPdfBase64({
                        templateId: tmpl.templateId,
                        relatedRecordId: this.recordId
                    });
                    if (this._previewRunId !== runId) {
                        return;
                    }
                    docs.push({
                        id: tmpl.id,
                        name: label,
                        url: pdfBase64 ? this._pdfObjectUrlFromBase64(pdfBase64) : '',
                        error: pdfBase64 ? '' : 'Preview unavailable for ' + tmpl.name
                    });
                } catch (err) {
                    docs.push({
                        id: tmpl.id,
                        name: label,
                        url: '',
                        error: 'Failed to generate preview for ' + tmpl.name + ': ' + this._errorMessage(err)
                    });
                }
            }
            this.previewDocuments = docs;
        } catch (err) {
            if (this._previewRunId !== runId) {
                return;
            }
            this.previewDocuments = [
                {
                    id: 'error',
                    name: 'Preview',
                    url: '',
                    error: 'Failed to generate preview: ' + this._errorMessage(err)
                }
            ];
        } finally {
            clearTimeout(timeoutId);
            if (this._previewRunId === runId) {
                this.previewStatus = '';
                this.previewLoading = false;
            }
        }
    }

    handleClosePreview() {
        this.showPreviewModal = false;
        this.previewStatus = '';
        this._previewRunId = (this._previewRunId || 0) + 1;
        this._revokePreviewUrls();
        this.previewDocuments = [];
    }

    handleSendFromPreview() {
        this.showPreviewModal = false;
        this.previewStatus = '';
        this._previewRunId = (this._previewRunId || 0) + 1;
        this._revokePreviewUrls();
        this.handleGenerate();
    }

    _pdfObjectUrlFromBase64(pdfBase64) {
        const byteCharacters = atob(pdfBase64);
        const byteArrays = [];
        const sliceSize = 1024;
        for (let offset = 0; offset < byteCharacters.length; offset += sliceSize) {
            const slice = byteCharacters.slice(offset, offset + sliceSize);
            const byteNumbers = new Array(slice.length);
            for (let i = 0; i < slice.length; i++) {
                byteNumbers[i] = slice.charCodeAt(i);
            }
            byteArrays.push(new Uint8Array(byteNumbers));
        }
        return URL.createObjectURL(new Blob(byteArrays, { type: 'application/pdf' }));
    }

    _errorMessage(err) {
        if (err && err.body && err.body.message) {
            return err.body.message;
        }
        if (err && err.message) {
            return err.message;
        }
        return 'Unknown error';
    }

    _revokePreviewUrls() {
        for (const doc of this.previewDocuments || []) {
            if (doc.url && doc.url.startsWith('blob:')) {
                URL.revokeObjectURL(doc.url);
            }
        }
    }

    // --- Signer Row Handlers ---

    handleAddSigner() {
        // Dura: when every template role already has a signer, the extra person can only
        // be a copy (they would have nowhere to sign), so the row starts as one.
        const fields = newRecipientFields();
        if (this.templateRoles.length > 0 && this.missingRoles.length === 0) {
            fields.recipientType = 'Copy';
        }
        this.signers = [
            ...this.signers,
            {
                id: ++signerIdCounter,
                roleName: '',
                contactId: '',
                signerName: '',
                signerEmail: '',
                ...fields
            }
        ];
    }

    // Dura #25 — Signs or Copy per recipient; for a copy, Send now or Send when complete.
    get recipientTypeOptions() {
        return [
            { label: 'Signs', value: 'Signer' },
            { label: 'Copy (no signature)', value: 'Copy' }
        ];
    }

    get copyWhenOptions() {
        return [
            { label: 'Send now', value: 'On_Send' },
            { label: 'Send when complete', value: 'On_Completion' }
        ];
    }

    // The rows with the flags the template needs (a copy has no role and no turn).
    get signerRows() {
        const roles = this.templateRoles;
        return this.signers.map((s) => decorateRecipient(s, roles, this.signers));
    }

    // Dura: the roles in the selected templates' signature tags, in order. Empty when the
    // templates have no role tags (the role is then a free-text label).
    get templateRoles() {
        return this.roleSuggestions.map((r) => r.value);
    }

    // Dura: template roles nobody signs. A role without a signer would hand its signature
    // spots to the first signer, so Generate waits until each one has someone.
    get missingRoles() {
        const held = new Set(this.signers.filter((s) => !isCopyRow(s) && s.roleName).map((s) => s.roleName));
        return this.templateRoles.filter((r) => !held.has(r));
    }

    get hasMissingRoles() {
        return this.missingRoles.length > 0 && this.signers.length > 0;
    }

    get missingRolesText() {
        return this.missingRoles.join(', ');
    }

    handleRecipientTypeChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        const recipientType = event.detail.value;
        // A copy has no role: clearing it frees the role for another signer.
        this.signers = this.signers.map((s, i) =>
            i === index ? { ...s, recipientType, roleName: recipientType === 'Copy' ? '' : s.roleName } : s
        );
    }

    handleCopyWhenChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        const copyWhen = event.detail.value;
        this.signers = this.signers.map((s, i) => (i === index ? { ...s, copyWhen } : s));
    }

    handleRemoveSigner(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        this.signers = this.signers.filter((_, i) => i !== index);
    }

    handleRoleChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        this.signers = this.signers.map((s, i) => (i === index ? { ...s, roleName: event.detail.value } : s));
    }

    async handleContactChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        const contactId = event.detail.recordId;
        if (!contactId) {
            this.signers = this.signers.map((s, i) =>
                i === index ? { ...s, contactId: '', signerName: '', signerEmail: '' } : s
            );
            return;
        }
        this.signers = this.signers.map((s, i) => (i === index ? { ...s, contactId } : s));
        try {
            const info = await getContactInfo({ contactId });
            this.signers = this.signers.map((s, i) =>
                i === index
                    ? { ...s, signerName: info.name || s.signerName, signerEmail: info.email || s.signerEmail }
                    : s
            );
        } catch (_err) {
            /* user can type manually */
        }
    }

    handleNameChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        this.signers = this.signers.map((s, i) => (i === index ? { ...s, signerName: event.target.value } : s));
    }

    handleEmailChange(event) {
        const index = parseInt(event.currentTarget.dataset.index, 10);
        this.signers = this.signers.map((s, i) => (i === index ? { ...s, signerEmail: event.target.value } : s));
    }

    // --- Generate ---

    async handleGenerate() {
        this.isLoading = true;
        this.error = undefined;
        try {
            const signersPayload = this.signers.map((s) => {
                const isCopy = s.recipientType === 'Copy';
                return {
                    // Dura #25: a copy needs no role; it never fills a signature tag.
                    // A copy has no signature spot; a signer on a template without role
                    // tags gets the label "Signer" when the box is left blank.
                    roleName: isCopy ? 'Copy' : s.roleName || 'Signer',
                    contactId: s.contactId || null,
                    signerName: s.signerName,
                    signerEmail: s.signerEmail,
                    recipientType: isCopy ? 'Copy' : 'Signer',
                    copyWhen: isCopy ? s.copyWhen || 'On_Send' : null
                };
            });
            const signersJson = JSON.stringify(signersPayload);

            const titleFormat = (this.documentTitleFormat || '').trim() || null;
            if (this.selectedTemplates.length === 1) {
                const single = this.selectedTemplates[0];
                // Consolidated signing (#170): single-template signing always uses the
                // guided PDF path — draw/type on the real PDF, walk field-to-field, with a
                // Certificate of Completion. Templates with {@Signature_Role:Order:Type}
                // tags position chips at those tags; tag-less legacy templates get an
                // auto-appended "Signatures" block server-side (option b). One path for all.
                const options = {
                    templateId: single.templateId,
                    relatedRecordId: this.recordId,
                    signersJson,
                    signingOrder: this.signingOrder,
                    documentTitleFormat: titleFormat,
                    emailMessage: (this.emailMessage || '').trim() || null,
                    emailSubject: (this.emailSubject || '').trim() || null,
                    requireVerification: this.requireVerificationValue,
                    prefillSignerEmail: this.prefillValue,
                    // Dura: what the sender sees is what is sent (template defaults pre-filled).
                    expiresOn: this.expiresOnValue,
                    reminderMode: this.reminderModeValue,
                    reminderEveryDays: this.isReminderEvery ? parseInt(this.reminderEveryValue, 10) : null,
                    remindersUntil: this.isReminderEvery ? this.remindersUntilValue || null : null
                };
                // #412 — existing record PDFs shown to the signer alongside the template.
                if (this.orderedSelectedAttachments.length > 0) {
                    options.attachedDocumentIds = this.orderedSelectedAttachments.map((f) => f.contentDocumentId);
                    options.attachedDocumentPosition = this.attachmentPosition;
                }
                // CxSAST: CSRF protection handled by Salesforce Aura/LWC framework
                this.signerResults = await createGuidedPdfSignatureRequestV2({ options });
            } else {
                const templateIds = this.selectedTemplates.map((t) => t.templateId);
                // CxSAST: CSRF protection handled by Salesforce Aura/LWC framework
                this.signerResults = await createPacketSignerRequest({
                    templateIdsJson: JSON.stringify(templateIds),
                    relatedRecordId: this.recordId,
                    signersJson,
                    signingOrder: this.signingOrder,
                    documentTitleFormat: titleFormat
                });
            }

            this.dispatchEvent(new CustomEvent('requestcreated'));
            this.showToast('Success', signerResultsToast(this.signerResults), 'success');
            if (this.showPreviousRequests) this.loadPreviousRequests();
        } catch (err) {
            this.error = 'Error generating links: ' + (err.body ? err.body.message : err.message);
        } finally {
            this.isLoading = false;
        }
    }

    // --- Previous Requests ---

    async handleShowPreviousRequests() {
        this.showPreviousRequests = !this.showPreviousRequests;
        if (this.showPreviousRequests && this.previousRequests.length === 0) {
            await this.loadPreviousRequests();
        }
    }

    async loadPreviousRequests() {
        try {
            const data = await getPendingSignatureRequests({ relatedRecordId: this.recordId });
            this.previousRequests = data.map((req) => ({
                ...req,
                actionsDisabled: req.status === 'Signed' || req.status === 'Cancelled',
                statusBadgeClass:
                    req.status === 'Signed'
                        ? 'slds-badge slds-theme_success'
                        : req.status === 'In Progress'
                          ? 'slds-badge slds-theme_warning'
                          : 'slds-badge',
                signers: (req.signers || []).map((s, i) => ({
                    ...s,
                    // Dura #25: a copy told only on completion has no link, so key on the row.
                    key: s.signerId || req.id + '-' + i,
                    hasLink: !!s.signerUrl,
                    copyLabel: s.isCopy ? copyLabel(s.copyWhen) : null,
                    statusIcon:
                        s.status === 'Signed'
                            ? 'utility:check'
                            : s.status === 'Viewed'
                              ? 'utility:preview'
                              : 'utility:clock',
                    statusVariant: s.status === 'Signed' ? 'success' : s.status === 'Viewed' ? 'warning' : 'bare'
                }))
            }));
        } catch (err) {
            this.showToast(
                'Error',
                'Failed to load previous requests: ' + (err.body ? err.body.message : err.message),
                'error'
            );
        }
    }

    handleCopyPreviousUrl(event) {
        this._copyToClipboard(event.currentTarget.dataset.url);
        this.showToast('Copied', 'Link copied to clipboard.', 'success');
    }

    handleViewRequest(event) {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: {
                recordId: event.currentTarget.dataset.requestId,
                actionName: 'view'
            }
        });
    }

    async handleResendRequest(event) {
        const requestId = event.currentTarget.dataset.requestId;
        const confirmed = window.confirm(
            'Resend this signature request to all unsigned signers?\n\n' +
                'New signing links will be emailed and the previous links will stop working.'
        );
        if (!confirmed) return;
        try {
            await resendSignatureRequest({ requestId });
            this.showToast('Resent', 'New signing links were emailed to all unsigned signers.', 'success');
            await this.loadPreviousRequests();
        } catch (err) {
            this.showToast('Unable to resend', err.body && err.body.message ? err.body.message : err.message, 'error');
        }
    }

    async handleRevokeRequest(event) {
        const requestId = event.currentTarget.dataset.requestId;
        const confirmed = window.confirm(
            'Revoke this signature request?\n\n' +
                'All unsigned signing links become invalid and signers can no longer sign. This cannot be undone.'
        );
        if (!confirmed) return;
        try {
            await cancelSignatureRequest({ requestId });
            this.showToast('Revoked', 'The signature request was revoked.', 'success');
            await this.loadPreviousRequests();
        } catch (err) {
            this.showToast('Unable to revoke', err.body && err.body.message ? err.body.message : err.message, 'error');
        }
    }

    handleCopyUrl(event) {
        this._copyToClipboard(event.currentTarget.dataset.url);
        this.showToast('Copied', 'Link copied to clipboard.', 'success');
    }

    async handleSignInPerson(event) {
        const signerId = event.currentTarget.dataset.signerId;
        const signerName = event.currentTarget.dataset.signerName || 'this signer';
        if (!signerId) {
            this.showToast(
                'Error',
                'Signer record is not available. Re-create the request to use In-Person Signing.',
                'error'
            );
            return;
        }
        const confirmed = window.confirm(
            `Confirm you have verified the identity of ${signerName} in person.\n\n` +
                `This bypasses email PIN verification. Your action will be recorded in the signature audit log.`
        );
        if (!confirmed) return;
        try {
            const url = await markSignerVerifiedInPerson({ signerId });
            if (url) {
                window.open(url, '_blank', 'noopener');
            }
            this.showToast(
                'Verified',
                `${signerName} marked as verified. Signing page opened in a new tab.`,
                'success'
            );
            // Keep the "previous requests" list in sync when the bypass was
            // triggered from a historical row (status flips to Viewed, and the
            // button hides once no longer eligible).
            await this.loadPreviousRequests();
        } catch (e) {
            const msg = e.body && e.body.message ? e.body.message : e.message || 'Unknown error.';
            this.showToast('Unable to mark verified', msg, 'error');
        }
    }

    handleCopyAllUrls() {
        const allText = this.signerResults
            .filter((r) => !!r.signerUrl)
            .map((r) => `${r.signerName}${r.roleName ? ' (' + r.roleName + ')' : ''}: ${r.signerUrl}`)
            .join('\n');
        this._copyToClipboard(allText);
        this.showToast('Copied', 'All links copied to clipboard.', 'success');
    }

    _copyToClipboard(text) {
        if (navigator.clipboard && window.isSecureContext) {
            navigator.clipboard.writeText(text);
        } else {
            const ta = document.createElement('textarea');
            ta.value = text;
            ta.style.position = 'fixed';
            ta.style.left = '-9999px';
            document.body.appendChild(ta);
            ta.focus();
            ta.select();
            try {
                document.execCommand('copy');
            } catch (_e) {
                /* fallback failed */
            }
            document.body.removeChild(ta);
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
