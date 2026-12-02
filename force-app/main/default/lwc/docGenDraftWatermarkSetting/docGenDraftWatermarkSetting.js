// Dura Composites Ltd. (#29): the draft watermark setting, shown in DocGen → Assets.
import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getDraftWatermarkSetting from '@salesforce/apex/DocGenDraftDocuments.getDraftWatermarkSetting';
import saveDraftWatermarkAssetKey from '@salesforce/apex/DocGenDraftDocuments.saveDraftWatermarkAssetKey';

export default class DocGenDraftWatermarkSetting extends LightningElement {
    @track options = [];
    assetKey = '';
    savedKey = '';
    hasFile = true;
    isBusy = true;

    connectedCallback() {
        this.load();
    }

    async load() {
        this.isBusy = true;
        try {
            const data = await getDraftWatermarkSetting();
            this.options = (data && data.options) || [];
            this.assetKey = (data && data.assetKey) || '';
            this.savedKey = this.assetKey;
            this.hasFile = !!(data && data.hasFile);
        } catch (e) {
            this.toast('Could not load the draft watermark', this.errMsg(e), 'error');
        } finally {
            this.isBusy = false;
        }
    }

    get saveDisabled() {
        return this.isBusy || !this.assetKey || this.assetKey === this.savedKey;
    }

    get clearDisabled() {
        return this.isBusy || !this.savedKey;
    }

    get showMissingFile() {
        return !!this.savedKey && !this.hasFile;
    }

    handleChange(event) {
        this.assetKey = event.detail.value;
    }

    handleSave() {
        this.save(this.assetKey);
    }

    handleClear() {
        this.save(null);
    }

    async save(key) {
        this.isBusy = true;
        try {
            await saveDraftWatermarkAssetKey({ assetKey: key });
            this.toast(key ? 'Draft watermark saved' : 'Draft watermark cleared', '', 'success');
        } catch (e) {
            this.toast('Could not save the draft watermark', this.errMsg(e), 'error');
        }
        await this.load();
    }

    errMsg(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Unknown error';
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
