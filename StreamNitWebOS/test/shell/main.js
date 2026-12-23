'use strict';
// Shows the app in an old Electron, whose browser is as old as the one of an LG TV. Written for Node 6.
const electron = require('electron'), path = require('path');
electron.app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');
electron.app.commandLine.appendSwitch('ignore-gpu-blacklist');
// Without the login of an earlier test.
electron.app.setPath('userData', require('fs').mkdtempSync(path.join(require('os').tmpdir(), 'streamnit-')));
electron.app.on('ready', () => {
  const w = new electron.BrowserWindow({ x: 0, y: 0, width: 1920, height: 1080, frame: false, useContentSize: true, show: true, webPreferences: { nodeIntegration: false, webSecurity: false, backgroundThrottling: false } });
  w.loadURL('file://' + path.resolve(__dirname, '../../app/index.html'));
  w.focus();
});
