/*
 * Sala de espera supervisionada (opt-in por avaliação).
 * Todos os estados críticos são validados pelo PostgreSQL.
 * Cada avatar exibe apenas o primeiro nome, com identificação limitada à própria turma.
 */
(() => {
  "use strict";
  const mp = window.ModeProva;
  const $ = id => document.getElementById(id);
  const cacheKey = "modoProva:lobby:" + mp.cfg.examSlug + (mp.teacherPreview ? ":preview" : "");
  const completedCacheKey = cacheKey + ":postExam";
  let token = null, approved = false, roomTimer = null, busy = false;
  let pos = {x:12,y:65}, lastMove = 0, peers = [], helpPending = false;
  let walkingTimer = null;
  let movementSender=null,pollBusy=false;
  let ownPositionInitialized=false;
  // Nós de avatar permanecem no DOM entre consultas; só posições/expressões mudam.
  const avatarNodes=new Map();
  let acceptEntry = null;
  let onScreen = false;
  let immersiveFallback = false;
  const curiosities=Array.isArray(window.LobbyCuriosities)
    ? window.LobbyCuriosities : [];
  let curiosityQueue=[],curiosityIndex=0,lastCuriosityAt=0;
  let releaseAnnounced=false,postCompleted=false;
  // Evita redesenhar os controles a cada poll de 2 s, que causa
  // oscilação visual no botão de revisão em dispositivos modestos.
  let accessViewKey=null;
  let gradeRequestedForToken=null;
  function shuffleCuriosities() {
    curiosityQueue=curiosities.map((_,i)=>i);
    for(let i=curiosityQueue.length-1;i>0;i--){
      const j=Math.floor(Math.random()*(i+1));
      [curiosityQueue[i],curiosityQueue[j]]=[curiosityQueue[j],curiosityQueue[i]];
    }
    curiosityIndex=0;
  }
  function nextCuriosity(){
    if(!curiosities.length){
      $("lobbyCuriosityText").textContent=
        "Aproveite para explorar a escola virtual enquanto aguarda o professor.";
      $("lobbyCuriosityCount").textContent="";
      $("lobbyNextCuriosity").disabled=true;
      return;
    }
    if(curiosityIndex>=curiosityQueue.length)shuffleCuriosities();
    const index=curiosityQueue[curiosityIndex++];
    $("lobbyCuriosityText").textContent=curiosities[index];
    $("lobbyCuriosityCount").textContent=curiosityIndex+" / "+curiosities.length;
    lastCuriosityAt=Date.now();
  }
  function resetCuriosities(){
    shuffleCuriosities();
    nextCuriosity();
  }
  function showReleaseNotice(){
    if(releaseAnnounced)return;
    releaseAnnounced=true;
    $("lobbyReleaseNotice").classList.remove("hidden");
  }
  const lobbyScreen = () => $("screenLobby");
  function isImmersive() {
    return immersiveFallback || document.fullscreenElement === lobbyScreen();
  }
  function syncFullscreenButton() {
    const expanded = isImmersive();
    const button = $("lobbyFullscreenButton");
    button.textContent = expanded ? "⤢ Sair da tela cheia" : "⛶ Tela cheia";
    button.setAttribute("aria-pressed",String(expanded));
    button.title = expanded ? "Voltar ao tamanho normal" : "Expandir a escola para toda a tela";
  }
  function fallbackImmersive(enable) {
    immersiveFallback=enable;
    lobbyScreen().classList.toggle("lobby-immersive",enable);
    document.body.classList.toggle("lobby-no-scroll",enable);
    syncFullscreenButton();
  }
  async function toggleFullscreen() {
    if(!onScreen)return;
    if(isImmersive()){
      if(document.fullscreenElement===lobbyScreen() && document.exitFullscreen){
        try { await document.exitFullscreen(); } catch { fallbackImmersive(false); }
      }else fallbackImmersive(false);
      syncFullscreenButton();
      return;
    }
    if(typeof lobbyScreen().requestFullscreen==="function"){
      try {
        await lobbyScreen().requestFullscreen();
        syncFullscreenButton();
        return;
      }catch { /* Alguns navegadores móveis impedem tela cheia nativa. */ }
    }
    fallbackImmersive(true);
  }
  function exitImmersive() {
    if(document.fullscreenElement===lobbyScreen()){
      document.exitFullscreen?.().catch(()=>{});
    }
    fallbackImmersive(false);
  }

  function displayMessage(message,kind="info") {
    mp.setMessage($("lobbyApprovalMessage"),message,kind);
  }
  function resetRoom() {
    mp.lobbyChat?.close();
    clearInterval(roomTimer);
    clearInterval(walkingTimer);walkingTimer=null;
    movementSender?.close();movementSender=null;
    pollBusy=false;
    ownPositionInitialized=false;
    for(const node of avatarNodes.values())clearTimeout(node.bubbleTimer);
    $("lobbyAvatars").textContent="";avatarNodes.clear();
    roomTimer = null; onScreen = false; approved = false;postCompleted=false;
    accessViewKey=null;
    gradeRequestedForToken=null;
    const ownResult=$("lobbyOwnResult");
    ownResult.textContent="";
    ownResult.classList.add("hidden");
    releaseAnnounced=false;
    $("lobbyReleaseNotice").classList.add("hidden");
    $("lobbyEnterExam").classList.add("hidden");
    $("lobbyReviewButton").classList.add("hidden");
    exitImmersive();
    token = null; peers = []; busy = false;
    sessionStorage.removeItem(cacheKey);
  }
  function status(name) {
    $("lobbyConnection").textContent = name;
  }
  function showRoom(studentName,completed=false) {
    postCompleted=!!completed;
    accessViewKey=null;
    gradeRequestedForToken=null;
    onScreen = true;
    movementSender?.close();
    movementSender=window.ModoProvaPerformance?.createLatestSender(
      payload=>mp.rpc("student_lobby_move",{
        p_lobby_token:token,p_x:payload.x,p_y:payload.y,p_emote:payload.emote
      }),{
        // Consolidar posições para evitar carga excessiva com até 30 tablets.
        minIntervalMs:550,
        onError:()=>status("Reconectando movimentação…")
      }
    )||null;
    $("lobbyStudentName").textContent = studentName
      ? "Bem-vindo(a), " + studentName + "." : "Aguardando o professor…";
    $("lobbyEnterExam").disabled = true;
    $("lobbyEnterExam").classList.add("hidden");
    $("lobbyStatusBadge").textContent = postCompleted?"Finalizada":"Aguardando";
    $("lobbyStatusBadge").className = "pill";
    displayMessage(postCompleted
      ?"Sua avaliação foi concluída. Aguarde seus colegas aqui no pátio; não é possível reabrir sua tentativa."
      :"Você entrou no pátio virtual. Aguarde o professor liberar sua prova.");
    releaseAnnounced=false;
    $("lobbyReleaseNotice").classList.add("hidden");
    resetCuriosities();
    updateAccessView();
    status("Conectando à sala de espera…");
    mp.lobbyChat?.open(token);
    if(postCompleted)void loadCompletedGrade();
  }

  async function loadCompletedGrade(){
    if(!postCompleted||!token||mp.teacherPreview||
       gradeRequestedForToken===token)return;
    const requestedToken=token;
    gradeRequestedForToken=token;
    const ownResult=$("lobbyOwnResult");
    ownResult.textContent="Consultando seu resultado...";
    ownResult.classList.remove("hidden");
    try{
      const review=await mp.rpc("student_exam_review",{
        p_lobby_token:requestedToken
      });
      if(token!==requestedToken||!postCompleted||!onScreen)return;
      if(review.score==null||review.max_score==null)
        throw new Error("Nota ainda não disponível");
      const displayed=window.ModoProvaGrades?.display
        ?window.ModoProvaGrades.display(review.score,review.max_score)
        :Number(review.score).toLocaleString("pt-BR",{maximumFractionDigits:2})+
          " / "+Number(review.max_score).toLocaleString("pt-BR");
      ownResult.textContent="Seu resultado: "+displayed+
        ". Use Revisar minha prova para consultar suas respostas.";
    }catch{
      if(token===requestedToken&&postCompleted&&onScreen)
        ownResult.textContent=
          "Resultado salvo. Use Revisar minha prova para consultá-lo.";
    }
  }
  function makeAvatar() {
    const a=document.createElement("div");
    a.className="lobby-avatar";
    a.setAttribute("role","img");
    const head=document.createElement("span");head.className="avatar-head";
    const body=document.createElement("span");body.className="avatar-body";
    const feet=document.createElement("span");feet.className="avatar-feet";
    const label=document.createElement("small");
    const emote=document.createElement("span");emote.className="avatar-emote";
    const bubble=document.createElement("span");bubble.className="avatar-chat-bubble hidden";
    a.append(head,body,feet,label,emote,bubble);
    return {a,label,emote,bubble,bubbleTimer:null};
  }
  function drawAvatars() {
    const root=$("lobbyAvatars");
    const present=new Set();
    peers.forEach((p,i)=>{
      const key=String(p.id??(p.self?"self":"peer-"+i));
      present.add(key);
      let node=avatarNodes.get(key);
      if(!node){
        node=makeAvatar();
        avatarNodes.set(key,node);
        root.appendChild(node.a);
      }
      node.a.className="lobby-avatar avatar-style-"+Number(p.style||0)+
        (p.self?" own-avatar":"");
      // A posição local tem prioridade: um poll antigo nunca deve puxar
      // nosso avatar de volta. A primeira leitura restaura a posição salva.
      if(p.self&&!ownPositionInitialized){
        pos=window.SupervisionUtils.clampPosition(Number(p.x),Number(p.y));
        ownPositionInitialized=true;
      }
      const x=p.self?pos.x:Number(p.x);
      const y=p.self?pos.y:Number(p.y);
      // Os colegas fazem uma transição CSS contínua entre leituras,
      // sem criar requisições adicionais ao servidor por quadro.
      node.a.style.left=Math.min(96,Math.max(4,Number.isFinite(x)?x:12))+"%";
      node.a.style.top=Math.min(91,Math.max(8,Number.isFinite(y)?y:65))+"%";
      const firstName=String(p.first_name||"Colega").trim().split(/\s+/)[0].slice(0,35);
      node.a.setAttribute("aria-label",p.self?"Seu personagem":"Colega "+firstName);
      node.label.textContent=p.self?"Você":firstName;
      const emote=({wave:"Olá!",question:"?",ready:"OK"})[p.emote]||"";
      node.emote.textContent=emote;
      node.emote.classList.toggle("hidden",!emote);
    });
    for(const [key,node] of avatarNodes){
      if(present.has(key))continue;
      clearTimeout(node.bubbleTimer);
      node.a.remove?.();
      avatarNodes.delete(key);
    }
  }
  function showBubble(senderId,message) {
    // Apenas mensagens públicas originam balões no mapa.
    const node=avatarNodes.get(String(senderId));
    if(!node)return;
    clearTimeout(node.bubbleTimer);
    node.bubble.textContent=String(message).slice(0,75);
    node.bubble.classList.remove("hidden");
    node.bubbleTimer=setTimeout(()=>node.bubble.classList.add("hidden"),5000);
  }
  function updateAccessView() {
    // O poll consulta presença a cada 2 s, mas o estado de acesso só precisa
    // ser atualizado quando muda (ex.: liberação ou finalização). Atualizar
    // classes e mensagens continuamente pode piscar/deslocar os botões.
    const key=[postCompleted,approved,busy,!!mp.teacherPreview].join(":");
    if(accessViewKey===key)return;
    accessViewKey=key;
    $("lobbyHelpButton").classList.remove("hidden");
    $("lobbyEnterExam").disabled=!approved || busy || postCompleted;
    $("lobbyEnterExam").classList.toggle("hidden",postCompleted||!approved);
    const reviewButton=$("lobbyReviewButton");
    const showReview=postCompleted&&!mp.teacherPreview;
    // A visibilidade permanece estável ao longo de todas as consultas da
    // mesma tentativa. Somente o encerramento confirmado habilita a revisão.
    if(reviewButton.classList.contains("hidden")===showReview){
      reviewButton.classList.toggle("hidden",!showReview);
    }
    $("lobbyStatusBadge").textContent=postCompleted?"Avaliação concluída":approved?"Prova liberada":"Aguardando prova";
    $("lobbyStatusBadge").className=postCompleted||approved?"pill ok":"pill";
    displayMessage(postCompleted
      ? "Avaliação finalizada. Aguarde aqui os demais colegas; sua nota e suas respostas estão preservadas."
      : approved
      ? "Prova autorizada. Abrindo automaticamente a tela de regras…"
      : "Você está na sala de espera. Aguarde a liberação da prova pelo professor.",
      postCompleted||approved?"ok":"info");
  }
  async function poll() {
    if (!token || !onScreen || document.hidden || pollBusy) return;
    // Evita acúmulo de solicitações quando a rede escolar fica lenta.
    pollBusy=true;
    try {
      const result=await mp.rpc("student_lobby_state",{p_lobby_token:token});
      peers = Array.isArray(result.peers)?result.peers:[];
      helpPending=!!result.help_pending;
      $("lobbyHelpButton").textContent = helpPending ? "Cancelar pedido de ajuda" : "Preciso de ajuda";
      status(result.is_active ? "Conectado à escola • atualização automática"
        : "Avaliação temporariamente indisponível.");
      const wasCompleted=postCompleted;
      postCompleted=postCompleted||!!result.finished;
      if(!wasCompleted&&postCompleted)void loadCompletedGrade();
      const nowApproved=!postCompleted && !!result.authorized && !!result.is_active;
      const newlyReleased=nowApproved&&!approved;
      approved=nowApproved;
      if(!approved && Date.now()-lastCuriosityAt>=24000)
        nextCuriosity();
      updateAccessView();
      drawAvatars();
      // A liberação não inicia a prova: abre a tela de regras, onde o aluno
      // ainda deve aceitar as condições e clicar para iniciar.
      if(newlyReleased)await enter();
    } catch(err) {
      status("Sem conexão com a sala. Suas respostas não foram afetadas; reconectando…");
    }finally{
      pollBusy=false;
    }
  }
  function beginPoll() {
    clearInterval(roomTimer);
    poll();
    // 2 s: menor latência entre colegas. pollBusy impede sobreposição.
    // 30 alunos geram ~15 leituras/s, sem sincronização por quadro.
    roomTimer=setInterval(poll,2000);
  }
  function setSession(value,studentName) {
    token=value;
    sessionStorage.setItem(cacheKey,JSON.stringify({token,studentName}));
    showRoom(studentName);
    updateAccessView();
    beginPoll();
  }
  async function join(name,onEntry) {
    // Na prévia, as operações da sala são simuladas localmente.
    acceptEntry=onEntry;
    let response;
    try {
      response=await mp.rpc("student_lobby_join",{
        p_exam_slug:mp.cfg.examSlug,p_student_name:name
      });
    } catch(err) {
      // Compatibilidade temporária com banco sem a migração de supervisão.
      // Um erro de rede ou de autorização NUNCA ativa o fallback.
      if(err.status===404) return false;
      throw err;
    }
    if (!response?.supervised) return false;
    if (!response.lobby_token) throw new Error("Não foi possível identificar a sala de espera");
    setSession(response.lobby_token,response.student_name||name);
    return true;
  }
  async function resume(onEntry) {
    // Prévia é sempre nova e não reutiliza sessão anterior.
    if(mp.teacherPreview) return false;
    let stored;
    try { stored=JSON.parse(sessionStorage.getItem(cacheKey)||"null"); } catch {return false;}
    if (!stored?.token) return false;
    acceptEntry=onEntry;
    token=stored.token;
    showRoom(stored.studentName,!!stored.completed);
    beginPoll();
    return true;
  }
  async function enter() {
    if (!approved || busy || !token || !acceptEntry) return;
    busy=true;
    $("lobbyEnterExam").disabled=true;
    try {
      const payload=await mp.rpc("student_lobby_enter",{
        p_lobby_token:token,p_user_agent:navigator.userAgent
      });
      // A prova usa sua própria política de tela cheia. Saia primeiro da
      // sala virtual para não exibir uma tela vazia durante a transição.
      if(document.fullscreenElement===lobbyScreen()){
        try { await document.exitFullscreen(); } catch {}
      }
      // O token do pátio fica somente nesta sessão do navegador e permite
      // retorno apenas após o banco confirmar a finalização da tentativa.
      if(!mp.teacherPreview)sessionStorage.setItem(completedCacheKey,JSON.stringify({
        token,studentName:payload.student_name||$("lobbyStudentName").textContent
      }));
      resetRoom();
      acceptEntry(payload);
    } catch(err) {
      displayMessage(err.message||"Não foi possível entrar. Solicite ajuda ao professor.","error");
      busy=false; $("lobbyEnterExam").disabled=!approved;
    }
  }
  function reviewToken(){
    // A conferência de pós-prova usa a sessão privada da sala.
    // Apenas um aluno que concluiu a tentativa vê este botão.
    if(mp.teacherPreview||!postCompleted)return null;
    return token;
  }
  function pauseForReview(){
    if(!postCompleted)return;
    clearInterval(roomTimer);roomTimer=null;onScreen=false;
    mp.lobbyChat?.close();
    exitImmersive();
  }
  async function returnCompleted() {
    if(mp.teacherPreview)return false;
    let stored;
    try{stored=JSON.parse(sessionStorage.getItem(completedCacheKey)||"null");}
    catch{return false;}
    if(!stored?.token)return false;
    const result=await mp.rpc("student_lobby_return",{p_lobby_token:stored.token});
    if(!result?.ok||!result.finished)throw new Error("Não foi possível confirmar o retorno à sala.");
    resetRoom();
    token=stored.token;
    showRoom(stored.studentName,true);
    sessionStorage.setItem(cacheKey,JSON.stringify({token,studentName:stored.studentName,completed:true}));
    beginPoll();
    return true;
  }
  async function resumeCompleted(){
    let saved;
    try{saved=JSON.parse(sessionStorage.getItem(cacheKey)||"null");}catch{return false;}
    if(!saved?.completed)return false;
    return returnCompleted();
  }
  async function move(dx,dy,emote=null,auto=false) {
    if(!auto){clearInterval(walkingTimer);walkingTimer=null;}
    if(!token || !onScreen) return;
    if(!emote && Date.now()-lastMove<95) return;
    lastMove=Date.now();
    const next=window.SupervisionUtils.clampPosition(pos.x+dx,pos.y+dy);
    if(dx||dy){pos=next;ownPositionInitialized=true;}
    const self=peers.find(p=>p.self);
    if(self){self.x=pos.x;self.y=pos.y;if(emote)self.emote=emote;drawAvatars();}
    if(movementSender){
      movementSender.push({x:pos.x,y:pos.y,emote},{urgent:!!emote});
    }else{
      // Fallback seguro para uma página antiga ainda no cache.
      try {
        await mp.rpc("student_lobby_move",{
          p_lobby_token:token,p_x:pos.x,p_y:pos.y,p_emote:emote
        });
      }catch{status("Reconectando movimentação…");}
    }
  }
  function walkToPoint(event) {
    if(!onScreen || !token)return;
    const map=$("lobbyMap");
    const bounds=map.getBoundingClientRect();
    if(!bounds.width||!bounds.height)return;
    const target=window.SupervisionUtils.clampPosition(
      (event.clientX-bounds.left)/bounds.width*100,
      (event.clientY-bounds.top)/bounds.height*100);
    clearInterval(walkingTimer);
    walkingTimer=setInterval(()=>{
      if(!onScreen){
        clearInterval(walkingTimer);walkingTimer=null;return;
      }
      const dx=target.x-pos.x,dy=target.y-pos.y;
      if(Math.abs(dx)<2.4 && Math.abs(dy)<2.4){
        clearInterval(walkingTimer);walkingTimer=null;return;
      }
      // Um passo por atualização: evita teletransporte e preserva os
      // controles de posição já existentes no Supabase.
      move(Math.sign(dx)*Math.min(5,Math.abs(dx)),
        Math.sign(dy)*Math.min(5,Math.abs(dy)),null,true);
    },110);
  }
  async function requestHelp() {
    if(!token || !onScreen) return;
    try{
      const r=await mp.rpc("student_lobby_help",{
        p_lobby_token:token,p_request:!helpPending
      });
      helpPending=!!r.help_pending;
      $("lobbyHelpButton").textContent=helpPending?"Cancelar pedido de ajuda":"Preciso de ajuda";
      displayMessage(helpPending
        ?"Pedido de ajuda enviado ao professor.":"Pedido de ajuda cancelado.");
    }catch{displayMessage("Não foi possível enviar o pedido. Confira a conexão.","warn");}
  }
  function setup() {
    const actions=[
      ["lobbyMoveUp",0,-5],["lobbyMoveDown",0,5],
      ["lobbyMoveLeft",-5,0],["lobbyMoveRight",5,0]
    ];
    actions.forEach(([id,x,y])=>$(id).addEventListener("click",()=>move(x,y)));
    [["lobbyEmoteWave","wave"],["lobbyEmoteQuestion","question"],
      ["lobbyEmoteReady","ready"]].forEach(([id,name])=>
      $(id).addEventListener("click",()=>move(0,0,name)));
    $("lobbyHelpButton").addEventListener("click",requestHelp);
    $("lobbyNextCuriosity").addEventListener("click",nextCuriosity);
    $("lobbyDismissRelease").addEventListener("click",()=>{
      $("lobbyReleaseNotice").classList.add("hidden");
    });
    $("lobbyFullscreenButton").addEventListener("click",toggleFullscreen);
    $("lobbyMap").addEventListener("click",walkToPoint);
    document.addEventListener("fullscreenchange",syncFullscreenButton);
    $("lobbyEnterExam").addEventListener("click",enter);
    $("lobbyReviewButton").addEventListener("click",()=>{
      if(postCompleted)mp.openFinishedReview?.();
    });
    document.addEventListener("keydown",e=>{
      if (!onScreen)return;
      if(e.key==="Escape" && immersiveFallback){
        fallbackImmersive(false);
        return;
      }
      if (["INPUT","TEXTAREA","SELECT"].includes(document.activeElement?.tagName)) return;
      if (e.key==="f"||e.key==="F"){
        e.preventDefault();
        toggleFullscreen();
        return;
      }
      const dirs={ArrowUp:[0,-5],ArrowDown:[0,5],ArrowLeft:[-5,0],
        ArrowRight:[5,0],w:[0,-5],s:[0,5],a:[-5,0],d:[5,0]};
      const d=dirs[e.key];if(d){e.preventDefault();move(...d);}
    });
    syncFullscreenButton();
    document.addEventListener("visibilitychange",()=>{
      if(onScreen && !document.hidden)poll();
    });
  }
  setup();
  mp.lobbyBridge={join,resume,returnCompleted,resumeCompleted,
    reviewToken,pauseForReview,reset:resetRoom,refresh:poll,showBubble};
})();
