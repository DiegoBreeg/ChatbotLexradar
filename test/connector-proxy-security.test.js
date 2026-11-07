import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';

const listen = (server) => new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve(server.address().port)));
function request(port, url, headers = {}, method = 'GET') {
  return new Promise((resolve, reject) => {
    const req = http.request({hostname:'127.0.0.1', port, path:url, method, headers}, (res) => {
      res.resume(); res.on('end', () => resolve({status:res.statusCode,headers:res.headers}));
    });
    req.on('error',reject); req.end();
  });
}

test('local proxy blocks browser CSRF, activation routes, cookie forwarding and redirects; expires readiness', async (t) => {
  const received=[];
  const upstream=http.createServer((req,res) => {
    received.push({url:req.url,headers:req.headers});
    if(req.url === '/api/redirect') { res.writeHead(302,{location:'https://external.example/'}); }
    else { res.writeHead(200,{'content-type':'application/json'}); }
    res.end('{}');
  });
  const upstreamPort=await listen(upstream);
  t.after(() => upstream.close());
  const reservation=http.createServer();
  const panelPort=await listen(reservation);
  await new Promise((resolve) => reservation.close(resolve));
  const directory=fs.mkdtempSync(path.join(os.tmpdir(),'proxy-security-'));
  t.after(() => fs.rmSync(directory,{recursive:true,force:true}));
  const statusFile=path.join(directory,'status.json');
  fs.writeFileSync(statusFile,JSON.stringify({tunnelConnected:true,connectionCheckedAt:new Date(Date.now()-60000).toISOString()}));
  const child=spawn(process.execPath,['client/connector-proxy.js'],{
    env:{...process.env,CONNECTOR_PANEL_PORT:String(panelPort),CONNECTOR_UPSTREAM_URL:'http://127.0.0.1:'+upstreamPort,BOT_ADMIN_TOKEN:'injected-test-token',CONNECTOR_STATUS_FILE:statusFile},
    stdio:['ignore','pipe','pipe']
  });
  t.after(() => child.kill());
  await new Promise((resolve,reject) => {
    const timer=setTimeout(() => reject(new Error('Proxy startup timeout')),5000);
    child.stdout.once('data',() => {clearTimeout(timer);resolve();});
    child.once('exit',(code) => {clearTimeout(timer);reject(new Error('Proxy exited '+code));});
  });
  assert.equal((await request(panelPort,'/api/campaigns',{origin:'https://hostile.example'},'POST')).status,403);
  assert.equal((await request(panelPort,'/api/campaigns',{'sec-fetch-site':'cross-site'},'POST')).status,403);
  assert.equal((await request(panelPort,'/connector/activate',{},'POST')).status,404);
  assert.equal((await request(panelPort,'/webhooks/evolution',{},'POST')).status,404);
  assert.equal(received.length,0);
  assert.equal((await request(panelPort,'/api/status',{origin:'http://127.0.0.1:'+panelPort,authorization:'Bearer user-input',cookie:'secret=browser-cookie'})).status,200);
  assert.equal(received[0].headers.authorization,'Bearer injected-test-token');
  assert.equal(received[0].headers.cookie,undefined);
  assert.equal((await request(panelPort,'/',{authorization:'Bearer user-input',cookie:'secret=browser-cookie'})).status,200);
  assert.equal(received[1].headers.authorization,undefined);
  const redirect=await request(panelPort,'/api/redirect');
  assert.equal(redirect.status,502);
  assert.equal(redirect.headers.location,undefined);
  const status=await fetch('http://127.0.0.1:'+panelPort+'/connector/status').then((res)=>res.json());
  assert.equal(status.ready,false);
  assert.equal(status.tunnelConnected,false);
  fs.writeFileSync(statusFile,'\uFEFF'+JSON.stringify({tunnelConnected:true,connectionCheckedAt:new Date().toISOString(),lexradarDetected:true,eligibleCount:3}));
  const windowsStatus=await fetch('http://127.0.0.1:'+panelPort+'/connector/status').then((res)=>res.json());
  assert.equal(windowsStatus.ready,true);
  assert.equal(windowsStatus.lexradarDetected,true);
  assert.equal(windowsStatus.eligibleCount,3);
});
