const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const {createHash, randomUUID} = require('node:crypto');
const {Readable} = require('node:stream');
const {pipeline} = require('node:stream/promises');

const name = 'texlive-v33.zip';
const release = 'https://github.com/xiezhengyi1/LaTeX-Desk/releases/download/v' + require('./package.json').version + '/';

class TeXResources {
    constructor(directory, request = fetch, checksumFile = path.join(__dirname,'texlive-v33.sha256')) {
        this.directory = directory;
        this.file = path.join(directory, name);
        this.request = request;
        this.checksumFile = checksumFile;
        this.error = '';
    }

    get installed() {
        const stat = fs.statSync(this.file, {throwIfNoEntry:false});
        return stat?.isFile() && stat.size > 0 ? this.file : undefined;
    }

    status() {
        return {installed:!!this.installed, busy:!!this.task, error:this.error,
                received:this.received || 0, total:this.total || 0};
    }

    start() {
        if (this.task || this.installed) return this.task;
        this.error = '';
        this.total = this.received = 0;
        this.controller = new AbortController();
        this.task = this.download(this.controller.signal).catch(error => {
            if (!this.controller.signal.aborted) this.error = error.message;
        }).finally(() => { this.task = this.controller = null; });
        return this.task;
    }

    cancel() { this.controller?.abort(); }

    async download(signal) {
        const get = async asset => {
            const response = await this.request(release + asset, {signal});
            if (response.status !== 200 || (response.url && !response.url.startsWith('https://'))) {
                throw Error('无法下载离线资源 (HTTP ' + response.status + ')');
            }
            return response;
        };
        const checksums = fs.existsSync(this.checksumFile)
            ? await fsp.readFile(this.checksumFile, 'utf8')
            : await (await get('SHA256SUMS.txt')).text();
        const expected = checksums.match(/^([0-9a-f]{64})[ \t]+texlive-v33\.zip\r?$/im)?.[1];
        if (!expected) throw Error('无法读取离线资源校验码。');
        await fsp.mkdir(this.directory, {recursive:true});
        const part = path.join(this.directory, randomUUID() + '.part');
        try {
            const response = await get(name);
            this.total = Number(response.headers.get('content-length')) || 0;
            const hash = createHash('sha256');
            const input = Readable.fromWeb(response.body);
            input.on('data', chunk => {
                hash.update(chunk);
                this.received += chunk.length;
            });
            await pipeline(input, fs.createWriteStream(part,{flags:'wx'}), {signal});
            if (!this.received || hash.digest('hex') !== expected.toLowerCase()) {
                throw Error('离线资源校验失败，请重新下载。');
            }
            signal.throwIfAborted();
            await fsp.rename(part, this.file);
        } finally {
            await fsp.rm(part,{force:true});
        }
    }
}
module.exports = {TeXResources};
