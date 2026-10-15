import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {writeFile} from 'node:fs/promises';

test('real link resolution and Worker delivery reauthorize restriction and direct grants', {timeout: 30000}, async t => {
  assert.ok(process.env.CLOUD_UPLOAD_DYNAMODB_ENDPOINT, 'Required real DynamoDB Local endpoint');
  const fixture = spawn(process.execPath, ['test/app-fixture.js'], {env: {...process.env,
    OWNER_DOWNLOAD_REAL_INVITATIONS: 'true', OWNER_DOWNLOAD_REAL_EMAILS: 'true', OWNER_DOWNLOAD_LINK_SHARING: 'true',
    OWNER_DOWNLOAD_EDITOR_OPENING: 'true', OWNER_DOWNLOAD_APP_PUBLICATION: 'true',
    OWNER_DOWNLOAD_OWNER_ONLY: 'true'}, stdio: ['ignore','pipe','pipe']});
  let stderr='';fixture.stderr.on('data', chunk => {stderr+=chunk;});
  t.after(async () => {
    if (fixture.exitCode !== null || fixture.signalCode !== null) return;
    const stopped=new Promise(resolve => fixture.once('exit',resolve));fixture.kill();await stopped;
  });
  const info=await new Promise((resolve,reject) => {
    const lines=createInterface({input:fixture.stdout});
    lines.once('line',line=>{lines.close();resolve(JSON.parse(line));});
    fixture.once('exit',()=>reject(new Error(`Fixture failed: ${stderr}`)));
  });
  const api=async (path,method='GET',body,user='owner',extra={}) => {
    const response=await fetch(info.backend+path,{method,headers:{Authorization:'Bearer '+info.bearers[user],
      'Content-Type':'application/json',...extra},body:body?JSON.stringify(body):undefined});
    const data=await response.json();return {status:response.status,data};
  };
  assert.equal((await api('/control/publish','POST')).status,200);
  let current=(await api('/v1/cloud-projects/groups/cp-1/link')).data;
  const change=async (operation,mode,enabled=true) => {
    const result=await api('/v1/cloud-projects/groups/cp-1/link','PATCH',{operation_id:operation,
      expected_link_version:current.link_version,general_access:mode,enabled});
    assert.equal(result.status,200);current=(await api('/v1/cloud-projects/groups/cp-1/link')).data;
  };
  await change('create-restricted','restricted');const url=current.share_url;
  await change('enable-anyone','anyone');assert.equal(current.share_url,url);
  const token=new URL(url).searchParams.get('token');
  const resolved=await api('/v1/cloud-projects/share/resolve?','POST',{share_token:token},'recipient');
  assert.equal(resolved.status,200,JSON.stringify({code:resolved.data.code,mode:current.general_access}));
  assert.equal(resolved.data.cloud_project.role,'viewer');
  const manifest=await fetch(new URL('/v1/cloud-projects/groups/cp-1/members/cp-1/downloads',info.gateway),{
    method:'POST',headers:{Authorization:'Bearer '+info.bearers.recipient,'X-Mixroom-Share-Token':token}});
  assert.equal(manifest.status,200);const transfer=await manifest.json();
  assert.equal(transfer.access_source,'link');
  const read=method=>fetch(new URL(transfer.download_path,info.gateway),{method,headers:{Authorization:'Bearer '+info.bearers.recipient,
    'X-Mixroom-Download-Token':transfer.transfer_token}});
  const content=await read('GET');assert.equal(content.status,200);assert.equal((await content.arrayBuffer()).byteLength,transfer.size_bytes);
  await change('restrict','restricted');
  const deniedBefore=(await api('/control/state')).data.counts.objects;
  assert.equal((await read('HEAD')).status,403);
  const range=await fetch(new URL(transfer.download_path,info.gateway),{headers:{Authorization:'Bearer '+info.bearers.recipient,
    'X-Mixroom-Download-Token':transfer.transfer_token,Range:'bytes=0-1'}});
  assert.equal(range.status,403);assert.equal((await api('/control/state')).data.counts.objects,deniedBefore);
  // Run the production request/outbox handlers against the local provider too.
  // Inspect only safe outcomes; provider destinations and bodies stay private.
  const requestAccess=async operation=> {
    const result=await api('/v1/cloud-projects/groups/cp-1/requests','POST',{
      operation_id:operation,kind:'access'},'recipient',{'X-Mixroom-Share-Token':token});
    assert.equal(result.status,200);return result.data.request;
  };
  const decide=async (request,decision,operation)=> {
    const result=await api('/v1/cloud-projects/groups/cp-1/requests/'+encodeURIComponent(request.request_id),'PATCH',{
      operation_id:operation,expected_request_version:request.request_version,decision});
    assert.equal(result.status,200);return result.data;
  };
  const delivered=async ()=> {
    assert.equal((await api('/control/deliver-emails','POST',{})).status,200);
    return (await api('/control/email-messages')).data.messages;
  };
  const first=await requestAccess('access-before-decline');
  let messages=await delivered();assert.equal(messages.length,1);
  assert.ok(messages[0].TextBody.includes('requested access'),'Owner receives an access request');
  await decide(first,'decline','decline-access');
  messages=await delivered();assert.equal(messages.length,2);
  const privateTitle=(await api('/control/state')).data.cloud_projects[0].name;
  assert.ok(!messages[1].TextBody.includes(privateTitle),'Decline reveals no private title');
  const second=await requestAccess('access-after-decline');
  const duplicate=await requestAccess('duplicate-pending-access');
  assert.equal(duplicate.request_cycle_id,second.request_cycle_id);
  messages=await delivered();assert.equal(messages.length,3);
  assert.equal((await decide(second,'approve','approve-view-access')).role,'viewer');
  messages=await delivered();assert.equal(messages.length,4);
  assert.ok(messages[3].TextBody.includes('View access'),'Approval email matches the default role');
  assert.equal((await delivered()).length,4,'Accepted events are not sent again');
  assert.equal((await read('HEAD')).status,200);
  assert.equal((await api('/v1/cloud-projects/groups/cp-1/grants','POST',{
    operation_id:'direct-after-link',recipient:'recipient',role:'viewer'})).status,200);
  assert.equal((await read('HEAD')).status,200);
  await change('disable','restricted',false);
  assert.equal((await read('HEAD')).status,200);
  if (process.env.CLOUD_LINK_DELIVERY_REPORT) {
    await writeFile(process.env.CLOUD_LINK_DELIVERY_REPORT,JSON.stringify({completed:true,
      provider:'local Postmark-compatible fixture',accepted_messages:4,
      duplicate_pending_request_reused:true,accepted_events_not_resent:true,
      declined_private_title_omitted:true,approval_role:'viewer',
      denied_requests_fetched_no_object:true,direct_grant_survived_disable:true},null,2));
  }
});
