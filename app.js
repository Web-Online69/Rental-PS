(() => {
  const cfg = window.CATATAN_PS_CONFIG || {};
  const configured = cfg.supabaseUrl && cfg.supabaseUrl.startsWith('https://') && cfg.supabaseAnonKey && cfg.supabaseAnonKey !== 'ISI_SUPABASE_PUBLISHABLE_KEY';
  const $ = id => document.getElementById(id);
  const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const money = n => 'Rp' + Math.round(Number(n) || 0).toLocaleString('id-ID');
  const dateKey = d => { const x = new Date(d); return `${x.getFullYear()}-${String(x.getMonth()+1).padStart(2,'0')}-${String(x.getDate()).padStart(2,'0')}`; };
  const fmtTime = d => new Date(d).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'});
  const fmtDate = d => new Date(d).toLocaleDateString('id-ID',{day:'2-digit',month:'short'});
  let db = null, rows = {units:[],snacks:[],sessions:[],sales:[],extensions:[],settings:{outage_active:false,outage_total_ms:0}}, selectedHours = 1, toastTimer;
  const today = dateKey(new Date());

  let installPrompt = null;
  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault(); installPrompt = event; $('installApp').classList.remove('hidden');
  });
  $('installApp').onclick = async () => {
    if (!installPrompt) return;
    installPrompt.prompt(); await installPrompt.userChoice; installPrompt = null; $('installApp').classList.add('hidden');
  };
  window.addEventListener('appinstalled', () => { $('installApp').classList.add('hidden'); showToast('Rental PS dipasang di HP.'); });

  function showToast(message){const el=$('toast');el.textContent=message;el.classList.add('show');clearTimeout(toastTimer);toastTimer=setTimeout(()=>el.classList.remove('show'),2500)}
  function setSync(ok,label){const el=$('syncState');el.textContent=label|| (ok?'Tersinkron':'Menghubungkan ulang');el.classList.toggle('offline',!ok)}
  async function refresh(){
    if(!db)return;
    const [units,snacks,sessions,sales,settings,extensions]=await Promise.all([
      db.from('ps_units').select('*').eq('active',true).order('created_at'),
      db.from('ps_snacks').select('*').eq('active',true).order('name'),
      db.from('ps_sessions').select('*').order('start_at',{ascending:false}),
      db.from('ps_sales').select('*').order('created_at',{ascending:false}),
      db.from('ps_settings').select('*').eq('id',1).single(),
      db.from('ps_session_extensions').select('*').order('created_at',{ascending:true})
    ]);
    const error=[units,snacks,sessions,sales,settings,extensions].find(x=>x.error)?.error;
    if(error){setSync(false,'Gagal memuat');console.error(error);showToast('Data gagal dimuat. Periksa koneksi.');return;}
    rows={units:units.data||[],snacks:snacks.data||[],sessions:sessions.data||[],sales:sales.data||[],extensions:extensions.data||[],settings:settings.data||{outage_active:false,outage_total_ms:0}};
    setSync(true,'Tersinkron');render();
  }
  function active(s){return !s.end_at}
  function outagePassed(){return rows.settings.outage_active&&rows.settings.outage_started_at?Math.max(0,Date.now()-new Date(rows.settings.outage_started_at).getTime()):0}
  function elapsedMs(s){const ongoing=outagePassed();const paused=Math.max(0,Number(rows.settings.outage_total_ms||0)-Number(s.outage_total_at_start||0))+ongoing;return Math.max(0,Date.now()-new Date(s.start_at).getTime()-paused)}
  function extraMinutes(s){return Number(s.extra_hours||0)*60+Number(s.extra_minutes||0)}
  function remainingMs(s){return Math.max(0,(Number(s.package_hours)*60+extraMinutes(s))*60000-elapsedMs(s))}
  function resumeTime(s){const {outage_active,outage_last_started_at,outage_last_resumed_at}=rows.settings,cutoff=outage_last_started_at||outage_last_resumed_at;if(outage_active||!outage_last_resumed_at||!cutoff||new Date(s.start_at).getTime()>new Date(cutoff).getTime())return null;return outage_last_resumed_at}
  function fmtRemain(ms){const total=Math.ceil(ms/60000),h=Math.floor(total/60),m=total%60;return `${h}j ${String(m).padStart(2,'0')}m`}
  function durationLabel(minutes){const h=Math.floor(minutes/60),m=minutes%60;return [h?`${h} jam`:null,m?`${m} menit`:null].filter(Boolean).join(' ')}
  function extraCharge(minutes,rate){return Math.floor(minutes/60)*Number(rate)+((minutes%60)>=30?3000:0)}
  function salesFor(id){return rows.sales.filter(x=>x.session_id===id)}
  function saleTotal(x){return Number(x.qty)*Number(x.unit_price)}
  function rentCost(s){return Number(s.package_hours)*Number(s.hourly_rate)+extraCharge(extraMinutes(s),s.hourly_rate)}
  function snackCost(s){return salesFor(s.id).reduce((n,x)=>n+saleTotal(x),0)}
  function totalSession(s){return rentCost(s)+snackCost(s)}
  function extensionsFor(id){return rows.extensions.filter(x=>x.session_id===id)}
  function invoiceLines(s){const rate=Number(s.hourly_rate),base=Number(s.package_hours)*rate,minutes=extraMinutes(s),events=extensionsFor(s.id),logged=events.reduce((n,x)=>n+Number(x.duration_minutes),0),unlogged=Math.max(0,minutes-logged),legacy=unlogged?`<div class="invoice-line"><span>Tambahan ${durationLabel(unlogged)}</span><strong>${money(extraCharge(unlogged,rate))}</strong></div>`:'';return `<div class="invoice-line"><span>Main ${s.package_hours} jam</span><strong>${money(base)}</strong></div>${legacy}${events.map(x=>`<div class="invoice-line"><span>Tambahan ${durationLabel(Number(x.duration_minutes))}</span><strong>${money(x.amount)}</strong></div>`).join('')}${salesFor(s.id).map(x=>`<div class="invoice-line"><span>${esc(x.snack_name)} × ${x.qty}</span><strong>${money(saleTotal(x))}</strong></div>`).join('')}`}
  function render(){renderOptions();renderActive();renderHistory();renderMasters();renderStats();renderReport();$('outageBanner').classList.toggle('hidden',!rows.settings.outage_active);$('powerOutage').disabled=rows.settings.outage_active;$('powerOutage').textContent=rows.settings.outage_active?'Listrik padam':'Mati lampu';}
  function renderOptions(){
    const ps=$('psSelect'), previous=ps.value, busy=new Set(rows.sessions.filter(active).map(s=>s.unit_id));
    ps.innerHTML=rows.units.map(u=>`<option value="${esc(u.id)}" ${busy.has(u.id)?'disabled':''}>${esc(u.name)} · ${money(u.hourly_rate)}/jam${busy.has(u.id)?' (dipakai)':''}</option>`).join('');
    if(previous&&rows.units.some(u=>u.id===previous&&!busy.has(u.id)))ps.value=previous;
    const u=rows.units.find(x=>x.id===ps.value);$('rateText').textContent=u?`${money(u.hourly_rate)} × ${selectedHours} jam`:'Semua unit sedang dipakai';$('sessionPrice').textContent=u?money(u.hourly_rate*selectedHours):money(0);
    const sess=$('saleSession'), current=sess.value;
    sess.innerHTML='<option value="">Penjualan umum</option>'+rows.sessions.filter(active).map(s=>`<option value="${esc(s.id)}">${esc(s.customer)} · ${esc(s.unit_name)}</option>`).join('');if(rows.sessions.some(s=>s.id===current&&active(s)))sess.value=current;
    $('buyerWrap').classList.toggle('hidden',!!sess.value);
    $('snackSelect').innerHTML=rows.snacks.length?rows.snacks.map(x=>`<option value="${esc(x.id)}">${esc(x.name)} · ${money(x.price)}</option>`).join(''):'<option value="">Belum ada jajanan</option>';
  }
  function renderActive(){
    const list=rows.sessions.filter(active).sort((a,b)=>new Date(a.start_at)-new Date(b.start_at));
    $('activeSessions').classList.toggle('empty-state',!list.length);
    $('activeSessions').innerHTML=list.length?list.map(s=>{const paused=rows.settings.outage_active,choices=Array.from({length:10},(_,i)=>(i+1)*30),resumed=resumeTime(s);return `<article class="session ${paused?'is-paused':''}"><div class="session-top"><div><div class="session-name">${esc(s.customer)}</div><div class="session-meta">${esc(s.unit_name)} · Mulai ${fmtTime(s.start_at)}</div></div></div><div class="invoice-box"><div class="invoice-caption">Rincian tagihan</div><div class="invoice-lines">${invoiceLines(s)}</div><div class="invoice-total"><span>Total</span><strong>${money(totalSession(s))}</strong></div></div><div class="remaining"><span>${paused?'Sisa waktu saat mati lampu':remainingMs(s)===0?'Waktu paket habis':'Sisa waktu main'}</span><strong>${fmtRemain(remainingMs(s))}</strong></div>${resumed?`<div class="resume-meta">Listrik menyala kembali pukul ${fmtTime(resumed)}</div>`:''}<div class="actions"><div class="add-time-control"><select class="hour-select" data-hour-select aria-label="Pilih tambahan waktu">${choices.map(min=>`<option value="${min}" ${min===60?'selected':''}>${durationLabel(min)} · ${money(extraCharge(min,s.hourly_rate))}</option>`).join('')}</select><button class="small-btn" data-add-hours="${esc(s.id)}" data-rate="${Number(s.hourly_rate)}">Tambah 1 jam · ${money(s.hourly_rate)}</button></div><button class="small-btn finish" data-finish="${esc(s.id)}">Akhiri sesi</button></div></article>`}).join(''):'Belum ada sesi aktif.';
    document.querySelectorAll('[data-hour-select]').forEach(select=>select.onchange=()=>{const minutes=Number(select.value),button=select.closest('.add-time-control').querySelector('[data-add-hours]');button.textContent=`Tambah ${durationLabel(minutes)} · ${money(extraCharge(minutes,Number(button.dataset.rate)))}`;});
    document.querySelectorAll('[data-add-hours]').forEach(b=>b.onclick=async()=>{const minutes=Number(b.closest('.add-time-control').querySelector('[data-hour-select]').value),{error}=await db.rpc('ps_add_session_time',{p_session_id:b.dataset.addHours,p_minutes:minutes});if(error){console.error(error);showToast('Gagal menambah waktu. Sesi tetap seperti semula.');return}await refresh();showToast(`Tambahan ${durationLabel(minutes)} · ${money(extraCharge(minutes,Number(b.dataset.rate)))} dicatat.`);});
    document.querySelectorAll('[data-finish]').forEach(b=>b.onclick=async()=>{if(!confirm('Akhiri sesi ini?'))return;const {error}=await db.rpc('ps_finish_session',{p_session_id:b.dataset.finish});if(error){console.error(error);showToast('Gagal mengakhiri sesi.');return}await refresh();showToast('Sesi selesai dicatat.');});
  }
  function renderHistory(){const list=rows.sessions.filter(s=>s.end_at&&dateKey(s.end_at)===today);$('history').classList.toggle('empty-state',!list.length);$('history').innerHTML=list.length?list.map(s=>`<article class="history-item"><div class="invoice-head"><div><strong>${esc(s.customer)} · ${esc(s.unit_name)}</strong><small>${fmtDate(s.start_at)} · ${fmtTime(s.start_at)}–${fmtTime(s.end_at)}</small></div></div><div class="invoice-lines">${invoiceLines(s)}</div><div class="invoice-total"><span>Total</span><strong>${money(totalSession(s))}</strong></div></article>`).join(''):'Belum ada catatan hari ini.'}
  function renderStats(){const done=rows.sessions.filter(s=>s.end_at&&dateKey(s.end_at)===today),sales=rows.sales.filter(x=>dateKey(x.created_at)===today);$('activeCount').textContent=rows.sessions.filter(active).length;$('doneCount').textContent=done.length;$('incomeToday').textContent=money(done.reduce((n,s)=>n+totalSession(s),0)+sales.filter(x=>!x.session_id).reduce((n,x)=>n+saleTotal(x),0));$('snackQtyToday').textContent=sales.reduce((n,x)=>n+Number(x.qty),0);$('today').textContent=new Date().toLocaleDateString('id-ID',{weekday:'long',day:'numeric',month:'long'});}
  function renderMasters(){
    $('psMasterList').innerHTML=rows.units.length?rows.units.map(u=>`<div class="master-item"><div class="item-main"><strong>${esc(u.name)} · ${esc(u.console_type)}</strong><small>${money(u.hourly_rate)} / jam${rows.sessions.some(s=>active(s)&&s.unit_id===u.id)?' · Sedang dipakai':''}</small></div><div class="actions"><button class="small-btn" data-edit-unit="${esc(u.id)}">Ubah</button><button class="small-btn finish" data-delete-unit="${esc(u.id)}">Hapus</button></div></div>`).join(''):'<div class="empty-state">Belum ada unit PS.</div>';
    $('snackMasterList').innerHTML=rows.snacks.length?rows.snacks.map(x=>`<div class="master-item"><div class="item-main"><strong>${esc(x.name)}</strong><small>${money(x.price)} / item</small></div><div class="actions"><button class="small-btn" data-edit-snack="${esc(x.id)}">Ubah</button><button class="small-btn finish" data-delete-snack="${esc(x.id)}">Hapus</button></div></div>`).join(''):'<div class="empty-state">Belum ada jajanan.</div>';
    document.querySelectorAll('[data-edit-unit]').forEach(b=>b.onclick=()=>{const u=rows.units.find(x=>x.id===b.dataset.editUnit);if(!u)return;$('psEditId').value=u.id;$('psName').value=u.name;$('psType').value=u.console_type;$('psRate').value=u.hourly_rate;$('psCancel').classList.remove('hidden');$('psMasterForm').scrollIntoView({behavior:'smooth'});});
    document.querySelectorAll('[data-delete-unit]').forEach(b=>b.onclick=async()=>{const u=rows.units.find(x=>x.id===b.dataset.deleteUnit);if(!u||!confirm(`Hapus ${u.name} dari master? Riwayat transaksi tetap ada.`))return;const {error}=await db.from('ps_units').update({active:false}).eq('id',u.id);if(error){showToast('Unit gagal dihapus.');return}await refresh();});
    document.querySelectorAll('[data-edit-snack]').forEach(b=>b.onclick=()=>{const x=rows.snacks.find(z=>z.id===b.dataset.editSnack);if(!x)return;$('snackEditId').value=x.id;$('snackName').value=x.name;$('snackPrice').value=x.price;$('snackCancel').classList.remove('hidden');$('snackMasterForm').scrollIntoView({behavior:'smooth'});});
    document.querySelectorAll('[data-delete-snack]').forEach(b=>b.onclick=async()=>{const x=rows.snacks.find(z=>z.id===b.dataset.deleteSnack);if(!x||!confirm(`Hapus ${x.name} dari master? Rincian penjualan lama tetap tersimpan.`))return;const {error}=await db.from('ps_snacks').update({active:false}).eq('id',x.id);if(error){showToast('Jajanan gagal dihapus.');return}await refresh();});
  }
  function renderReport(){const day=$('reportDate').value||today,ss=rows.sessions.filter(s=>s.end_at&&dateKey(s.end_at)===day),sales=rows.sales.filter(x=>dateKey(x.created_at)===day),rent=ss.reduce((n,s)=>n+rentCost(s),0),snacks=sales.reduce((n,x)=>n+saleTotal(x),0);$('reportRent').textContent=money(rent);$('reportSnacks').textContent=money(snacks);$('reportTotal').textContent=money(rent+snacks);$('reportSessions').textContent=ss.length;$('reportCaption').textContent=new Date(day+'T12:00:00').toLocaleDateString('id-ID',{weekday:'long',day:'numeric',month:'long',year:'numeric'});const items=[...ss.map(s=>({date:s.end_at,title:`Sewa PS · ${s.customer}`,detail:`${s.unit_name} · ${durationLabel(Number(s.package_hours)*60+extraMinutes(s))}`,value:rentCost(s)})),...sales.map(x=>({date:x.created_at,title:`${x.snack_name} × ${x.qty}`,detail:`${x.customer||'Penjualan umum'}${x.unit_name?' · '+x.unit_name:''} · ${money(x.unit_price)} / item`,value:saleTotal(x)}))].sort((a,b)=>new Date(b.date)-new Date(a.date));$('reportList').classList.toggle('empty-state',!items.length);$('reportList').innerHTML=items.length?items.map(x=>`<article class="report-item"><div class="item-main"><strong>${esc(x.title)}</strong><small>${esc(x.detail)} · ${fmtTime(x.date)}</small></div><strong class="item-total">${money(x.value)}</strong></article>`).join(''):'Belum ada transaksi.';}
  function subscribe(){db.channel('ps-shared-data').on('postgres_changes',{event:'*',schema:'public'},payload=>{if(['ps_units','ps_snacks','ps_sessions','ps_session_extensions','ps_sales','ps_settings'].includes(payload.table))refresh();}).subscribe(status=>{if(status==='SUBSCRIBED')setSync(true,'Tersinkron');else if(status==='CHANNEL_ERROR'||status==='TIMED_OUT')setSync(false,'Menyambungkan…');});}
  async function start(){
    $('reportDate').value=today;
    if(!configured){setSync(false,'Database belum dikonfigurasi');return;}
    db=window.supabase.createClient(cfg.supabaseUrl,cfg.supabaseAnonKey);
    setSync(false,'Menghubungkan…');
    await refresh();
    subscribe();
  }
  document.querySelectorAll('[data-page]').forEach(btn=>btn.onclick=()=>{document.querySelectorAll('.tab').forEach(t=>t.classList.toggle('active',t===btn));document.querySelectorAll('.page').forEach(p=>p.classList.toggle('hidden',p.id!=='page-'+btn.dataset.page));if(btn.dataset.page==='reports')renderReport();});
  document.querySelectorAll('[data-hours]').forEach(b=>b.onclick=()=>{selectedHours=Number(b.dataset.hours);document.querySelectorAll('[data-hours]').forEach(x=>x.classList.toggle('active',x===b));renderOptions();});
  $('psSelect').onchange=()=>renderOptions();$('saleSession').onchange=()=>renderOptions();
  $('sessionForm').onsubmit=async e=>{e.preventDefault();if(rows.settings.outage_active){showToast('Tidak dapat memulai sesi saat listrik padam.');return}const {error}=await db.rpc('ps_start_session',{p_customer:$('customer').value.trim(),p_unit_id:$('psSelect').value,p_package_hours:selectedHours});if(error){console.error(error);showToast(error.message.includes('unit')?'Unit tidak tersedia. Muat ulang data.':'Sesi gagal dimulai.');return}$('customer').value='';selectedHours=1;document.querySelectorAll('[data-hours]').forEach(x=>x.classList.toggle('active',x.dataset.hours==='1'));await refresh();showToast('Sesi dimulai.');};
  $('saleForm').onsubmit=async e=>{e.preventDefault();const qty=Number($('saleQty').value);if(!Number.isInteger(qty)||qty<1){showToast('Jumlah minimal 1.');return}const {error}=await db.rpc('ps_record_sale',{p_session_id:$('saleSession').value||null,p_buyer:$('buyer').value.trim()||null,p_snack_id:$('snackSelect').value,p_qty:qty});if(error){console.error(error);showToast('Penjualan gagal dicatat.');return}$('saleQty').value='1';$('buyer').value='';await refresh();showToast('Penjualan dicatat.');};
  $('powerOutage').onclick=async()=>{if(!confirm('Jeda hitungan sisa waktu semua sesi aktif karena listrik padam?'))return;const {error}=await db.rpc('ps_set_power_outage',{p_active:true});if(error){showToast('Status listrik gagal disimpan.');return}await refresh();showToast('Waktu semua sesi dijeda.');};
  $('resumePower').onclick=async()=>{if(!confirm('Listrik sudah menyala dan hitungan waktu akan dilanjutkan?'))return;const {error}=await db.rpc('ps_set_power_outage',{p_active:false});if(error){showToast('Status listrik gagal diperbarui.');return}await refresh();showToast('Hitungan sisa waktu dilanjutkan.');};
  $('psMasterForm').onsubmit=async e=>{e.preventDefault();const id=$('psEditId').value,payload={name:$('psName').value.trim(),console_type:$('psType').value,hourly_rate:Number($('psRate').value)};if(!payload.name||!Number.isFinite(payload.hourly_rate)||payload.hourly_rate<0)return showToast('Periksa nama unit dan tarif.');const result=id?await db.from('ps_units').update(payload).eq('id',id):await db.from('ps_units').insert(payload);if(result.error){showToast(result.error.message.includes('duplicate')?'Nama unit sudah digunakan.':'Master PS gagal disimpan.');return}$('psMasterForm').reset();$('psEditId').value='';$('psCancel').classList.add('hidden');await refresh();showToast('Master PS disimpan.');};
  $('psCancel').onclick=()=>{$('psMasterForm').reset();$('psEditId').value='';$('psCancel').classList.add('hidden');};
  $('snackMasterForm').onsubmit=async e=>{e.preventDefault();const id=$('snackEditId').value,payload={name:$('snackName').value.trim(),price:Number($('snackPrice').value)};if(!payload.name||!Number.isFinite(payload.price)||payload.price<0)return showToast('Periksa nama jajanan dan harga.');const result=id?await db.from('ps_snacks').update(payload).eq('id',id):await db.from('ps_snacks').insert(payload);if(result.error){showToast(result.error.message.includes('duplicate')?'Nama jajanan sudah terdaftar.':'Master jajanan gagal disimpan.');return}$('snackMasterForm').reset();$('snackEditId').value='';$('snackCancel').classList.add('hidden');await refresh();showToast('Master jajanan disimpan.');};
  $('snackCancel').onclick=()=>{$('snackMasterForm').reset();$('snackEditId').value='';$('snackCancel').classList.add('hidden');};
  $('reportDate').onchange=renderReport;
  $('exportCsv').onclick=()=>{const day=$('reportDate').value||today,ss=rows.sessions.filter(s=>s.end_at&&dateKey(s.end_at)===day),sales=rows.sales.filter(x=>dateKey(x.created_at)===day);if(!ss.length&&!sales.length)return showToast('Belum ada transaksi pada tanggal ini.');const lines=[['Tanggal','Jenis','Pelanggan','Unit','Keterangan','Jumlah','Tarif','Total'],...ss.map(s=>[day,'Sewa PS',s.customer,s.unit_name,`Main ${s.package_hours} jam + tambahan ${durationLabel(extraMinutes(s))||'0 menit'}`,1,s.hourly_rate,rentCost(s)]),...sales.map(x=>[day,'Jajanan',x.customer||'Penjualan umum',x.unit_name||'',x.snack_name,x.qty,x.unit_price,saleTotal(x)])];const csv=lines.map(r=>r.map(v=>'"'+String(v??'').replaceAll('"','""')+'"').join(',')).join('\r\n'),url=URL.createObjectURL(new Blob(['\ufeff'+csv],{type:'text/csv;charset=utf-8'})),a=document.createElement('a');a.href=url;a.download=`rekap-rental-ps-${day}.csv`;a.click();URL.revokeObjectURL(url);};
  setInterval(()=>{renderActive();renderStats();},15000);
  start().catch(error=>{console.error(error);setSync(false,'Koneksi gagal');showToast('Tidak dapat memuat data. Periksa koneksi internet.');});
})();
