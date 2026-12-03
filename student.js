(() => {
  "use strict";

  // Segurança: nunca permitir que a página de prévia execute fluxos reais de
  // estudante caso o interceptador preview-aluno.js não tenha carregado.
  if (/\/preview-aluno\.html$/.test(window.location.pathname)
      && window.ModeProva.teacherPreview !== true) {
    throw new Error("A prévia está indisponível; nenhuma tentativa foi iniciada.");
  }

  const { cfg, rpc, setMessage, setConnectionBadge } = window.ModeProva;

  const $ = (id) => document.getElementById(id);
  const screens = ["screenLogin", "screenLobby", "screenRules", "screenExam", "screenFinished"];

  const inFlightAnswerSaves = new Map();
  let state = {
    sessionToken: null,
    attemptId: null,
    studentName: null,
    examTitle: null,
    assessmentMode: "exam",
    durationMinutes: 0,
    maxOccurrences: 0,
    occurrences: 0,
    questions: [],
    answers: {},
    review: {},
    index: 0,
    startedAt: null,
    endsAt: null,
    status: null,
    active: false,
    supervised: false,
    helpPending: false,
    submitting: false,
    lastViolationAt: 0,
    lastViolationType: null,
    pendingSync: {}
  };

  // A prévia usa chaves locais próprias e nunca reutiliza uma tentativa de aluno.
  // Todos os RPCs de aluno na prévia são substituídos por preview-aluno.js.
  const isTeacherPreview = !!window.ModeProva.teacherPreview;
  const cachePrefix = `modoProva:${cfg.examSlug}${isTeacherPreview ? ":teacherPreview" : ""}`;
  const CACHE_KEY = cachePrefix + ":session";
  const ANSWER_CACHE_KEY = cachePrefix + ":answers";
  // Enquanto o aluno não concluir a revisão, a sessão de resultado fica
  // guardada somente nesta aba. Permite recuperá-la após recarregamento.
  const PENDING_REVIEW_KEY = cachePrefix + ":pendingReview";
  const RECOVERY_REQUEST_KEY = cachePrefix + ":reviewRecovery";
  let recoveryPolling=null,recoveryChecking=false;
  let recoveryRequestToken=null;

  function stopRecoveryPolling(){
    if(recoveryPolling){clearInterval(recoveryPolling);recoveryPolling=null;}
  }

  function storeRecoveryToken(value){
    recoveryRequestToken=value;
    try{
      if(value)sessionStorage.setItem(RECOVERY_REQUEST_KEY,value);
      else sessionStorage.removeItem(RECOVERY_REQUEST_KEY);
    }catch{/* O pedido continua válido no servidor enquanto esta tela estiver aberta. */}
  }

  function recoveryStatus(message){
    $("reviewRecoveryMessage").textContent=message;
  }

  function showRecoveryWaiting(){
    $("reviewRecoveryWaiting").classList.remove("hidden");
    $("btnRequestReviewRecovery").disabled=true;
    recoveryStatus("Aguardando confirmação do professor. A solicitação será consultada automaticamente.");
  }

  function cancelRecoveryWaiting(){
    stopRecoveryPolling();
    storeRecoveryToken(null);
    $("reviewRecoveryWaiting").classList.add("hidden");
    $("btnRequestReviewRecovery").disabled=isTeacherPreview;
  }

  async function checkRecoveryAuthorization(){
    const current=recoveryRequestToken;
    if(!current||recoveryChecking||document.hidden)return;
    recoveryChecking=true;
    try{
      const status=await rpc("student_review_recovery_status",{
        p_request_token:current
      });
      if(recoveryRequestToken!==current)return;
      if(status.status==="approved"){
        recoveryStatus("Autorização recebida. Abrindo sua revisão…");
        const review=await rpc("student_review_recovery_access",{
          p_request_token:current
        });
        if(recoveryRequestToken!==current)return;
        stopRecoveryPolling();
        state.active=false;
        state.sessionToken=null;
        state.supervised=false;
        state.recoveryToken=current;
        state.assessmentMode=review.assessment_mode||"exam";
        state.status=review.status;
        finishUi("Acesso de consulta autorizado pelo professor. Confira sua nota e as respostas registradas.",review);
      }else if(status.status==="denied"){
        cancelRecoveryWaiting();
        setMessage($("loginMessage"),
          "O professor não autorizou esta recuperação. Solicite orientação presencialmente.","warn");
      }else if(status.status==="expired"){
        cancelRecoveryWaiting();
        setMessage($("loginMessage"),
          "A solicitação expirou. Você pode solicitar outra autorização.","warn");
      }else{
        recoveryStatus("Aguardando autorização do professor. Permaneça nesta página.");
      }
    }catch(err){
      if(recoveryRequestToken===current){
        recoveryStatus("Não foi possível consultar agora. Verifique a conexão e use Verificar autorização.");
      }
    }finally{recoveryChecking=false;}
  }

  async function requestRecoveryReview(){
    if(isTeacherPreview)return;
    const studentName=$("studentNameInput").value.trim();
    if(!studentName){
      setMessage($("loginMessage"),"Informe seu nome completo antes de solicitar a revisão.","warn");
      return;
    }
    const btn=$("btnRequestReviewRecovery");
    btn.disabled=true;
    try{
      const result=await rpc("student_review_recovery_request",{
        p_exam_slug:cfg.examSlug,p_student_name:studentName
      });
      if(!result?.request_token)throw new Error("O servidor não confirmou o pedido.");
      storeRecoveryToken(result.request_token);
      setMessage($("loginMessage"),"Solicitação enviada. Aguarde a conferência de identidade pelo professor.","info");
      showRecoveryWaiting();
      stopRecoveryPolling();
      recoveryPolling=setInterval(checkRecoveryAuthorization,5000);
      await checkRecoveryAuthorization();
    }catch(err){
      btn.disabled=false;
      setMessage($("loginMessage"),humanError(err.message),"error");
    }
  }

  async function resumeRecoveryReview(){
    if(isTeacherPreview)return false;
    let saved=null;
    try{saved=sessionStorage.getItem(RECOVERY_REQUEST_KEY);}catch{}
    if(!saved)return false;
    storeRecoveryToken(saved);
    showRecoveryWaiting();
    recoveryPolling=setInterval(checkRecoveryAuthorization,5000);
    await checkRecoveryAuthorization();
    return true;
  }

  function rememberPendingReview(){
    if(isTeacherPreview||!state.supervised||!state.sessionToken)return;
    try{
      sessionStorage.setItem(PENDING_REVIEW_KEY,JSON.stringify({
        sessionToken:state.sessionToken,assessmentMode:state.assessmentMode
      }));
    }catch{/* O resultado permanece disponível pelo pátio. */}
  }

  function clearPendingReview(){
    try{sessionStorage.removeItem(PENDING_REVIEW_KEY);}catch{}
  }

  function showScreen(id) {
    screens.forEach(s => $(s).classList.toggle("hidden", s !== id));
  }

  function saveSessionCache() {
    if (!state.sessionToken) return;
    localStorage.setItem(CACHE_KEY, JSON.stringify({
      sessionToken: state.sessionToken,
      attemptId: state.attemptId
    }));
  }

  function clearSessionCache() {
    localStorage.removeItem(CACHE_KEY);
    localStorage.removeItem(ANSWER_CACHE_KEY);
    localStorage.removeItem(`${ANSWER_CACHE_KEY}:review`);
    localStorage.removeItem(`${ANSWER_CACHE_KEY}:pending`);
    localStorage.removeItem(`${ANSWER_CACHE_KEY}:events`);
  }

  function loadAnswerCache() {
    try { return JSON.parse(localStorage.getItem(ANSWER_CACHE_KEY) || "{}"); }
    catch { return {}; }
  }

  function saveAnswerCache() {
    localStorage.setItem(ANSWER_CACHE_KEY, JSON.stringify(state.answers));
  }

  function isFullscreen() {
    return !!document.fullscreenElement;
  }

  async function requestFullscreen() {
    const root = document.documentElement;
    if (root.requestFullscreen) {
      await root.requestFullscreen({ navigationUI: "hide" }).catch(() => null);
    }
  }

  function environmentChecks() {
    $("checkStorage").className = "dot";
    try {
      localStorage.setItem("__mp_test", "1");
      localStorage.removeItem("__mp_test");
      $("checkStorage").classList.add("ok");
    } catch { $("checkStorage").classList.add("bad"); }

    $("checkFullscreen").className = "dot " +
      (document.documentElement.requestFullscreen ? "ok" : "bad");

    $("checkOnline").className = "dot " + (navigator.onLine ? "ok" : "bad");

    const screenOk = window.innerWidth >= 800 && window.innerHeight >= 500;
    $("checkScreen").className = "dot " + (screenOk ? "ok" : "warn");
  }

  function seededNumber(text) {
    let h = 2166136261;
    for (let i = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return h >>> 0;
  }

  function shuffledOptions(options, seedText) {
    const arr = [...options];
    let seed = seededNumber(seedText) || 1;
    const rand = () => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return seed / 4294967296;
    };
    for (let i = arr.length - 1; i > 0; i--) {
      const j = Math.floor(rand() * (i + 1));
      [arr[i], arr[j]] = [arr[j], arr[i]];
    }
    return arr;
  }

  function normalizeQuestion(q) {
    const options = Array.isArray(q.options) ? q.options : [];
    return {
      id: q.id,
      type: q.type,
      stem: q.stem,
      // A ordem muda entre tentativas, mas permanece estável ao recarregar.
      // No simulado, mantém A–E em ordem para que as letras da correção
      // correspondam às alternativas vistas pelos estudantes.
      options: state.assessmentMode === "simulation"
        ? options
        : shuffledOptions(options, `${state.sessionToken || ""}:${q.id}`)
    };
  }

  function hydrate(payload) {
    state.sessionToken = payload.session_token;
    state.attemptId = payload.attempt_id;
    state.studentName = payload.student_name;
    state.examTitle = payload.exam_title;
    state.assessmentMode = payload.assessment_mode || "exam";
    state.supervised = !!payload.supervised ||
      sessionStorage.getItem("modoProva:supervised:" + cfg.examSlug) === "1";
    state.durationMinutes = payload.duration_minutes;
    state.maxOccurrences = payload.max_occurrences;
    state.occurrences = payload.occurrences || 0;
    state.questions = (payload.questions || []).map(normalizeQuestion);
    state.startedAt = payload.started_at || null;
    state.endsAt = payload.ends_at || null;
    state.status = payload.status;
    state.answers = payload.answers || loadAnswerCache() || {};
    state.review = payload.review_flags || JSON.parse(localStorage.getItem(`${ANSWER_CACHE_KEY}:review`) || "{}");
    saveSessionCache();
  }

  async function tryResume() {
    let cached = null;
    try { cached = JSON.parse(localStorage.getItem(CACHE_KEY) || "null"); }
    catch {}
    if (!cached?.sessionToken) return false;

    try {
      const payload = await rpc("resume_attempt", { p_session_token: cached.sessionToken });
      if (!payload) {
        clearSessionCache();
        return false;
      }
      hydrate(payload);
      if (payload.status === "submitted" || payload.status === "auto_submitted") {
        state.active=false;
        rememberPendingReview();
        let result=null;
        try{
          result=state.assessmentMode==="simulation"
            ?await rpc("simulation_result",{p_session_token:cached.sessionToken})
            :await rpc("student_exam_review",{p_session_token:cached.sessionToken});
        }catch{/* A tentativa continua finalizada; oferecer recuperação. */}
        finishUi("Avaliação já finalizada. Confira seu resultado antes de voltar à sala.",
          result||(state.assessmentMode==="exam"?ownAnswersPreview():null));
        if(!result)$("postExamMessage").textContent=
          "Não foi possível carregar a nota agora. Use Verificar resultado para consultar novamente.";
        return true;
      }
      if (payload.status === "ready") {
        renderRules();
        showScreen("screenRules");
      } else {
        state.active = true;
        renderExam();
        showScreen("screenExam");
        await requestFullscreen();
        startTimer();
        flushPendingAnswers();
      }
      return true;
    } catch {
      return false;
    }
  }

  async function enterWithName() {
    const studentName = $("studentNameInput").value.trim();
    if (!studentName) {
      setMessage($("loginMessage"), "Informe seu nome completo.", "warn");
      return;
    }
    $("btnEnter").disabled = true;
    setMessage($("loginMessage"), "Localizando estudante…", "info");
    try {
      // Em avaliações supervisionadas, nunca recebe questões ou token de prova
      // antes que o professor autorize o ingresso na sala de espera.
      const lobby = window.ModeProva.lobbyBridge;
      const admitted = await lobby?.join(studentName, payload => {
        hydrate(payload);
        renderRules();
        showScreen("screenRules");
      });
      if (admitted) {
        // A autorização pode chegar antes da conclusão do login: não ocultar
        // a tela de regras que a sala abriu automaticamente neste intervalo.
        showScreen(state.sessionToken?"screenRules":"screenLobby");
        setMessage($("loginMessage"), "", "info");
        return;
      }
      throw new Error("A sala de espera não está disponível. Solicite ao professor a verificação da configuração.");
    } catch (err) {
      setMessage($("loginMessage"), humanError(err.message), "error");
    } finally {
      $("btnEnter").disabled = false;
    }
  }

  function humanError(msg) {
    const m = String(msg || "");
    if (m.includes("Estudante não encontrado")) return "Nome não encontrado. Digite seu nome completo conforme a lista da turma.";
    if (m.includes("Nome ambíguo")) return "Há mais de um estudante com esse nome. Chame o professor.";
    if (m.includes("Estudante não encontrado nesta turma")) return "Nome não encontrado na turma selecionada. Chame o professor.";
    if (m.includes("sala de espera") || m.includes("autorização")) return "Aguarde autorização do professor na sala de espera.";
    if (m.includes("Avaliação indisponível")) return "Esta avaliação não está disponível neste momento.";
    if (m.includes("já iniciada")) return "Esta avaliação já foi iniciada para este estudante. Se for você, use o mesmo computador e chame o professor se a atividade não for retomada automaticamente.";
    if (m.includes("já finalizada")) return "Esta avaliação já foi finalizada para este estudante.";
    if (m.includes("configurada")) return m;
    return "Não foi possível acessar a avaliação. Verifique a conexão e tente novamente.";
  }

  function renderRules() {
    const isSimulation = state.assessmentMode === "simulation";
    $("loginHeading").textContent = isSimulation ? "Simulado" : "Avaliação";
    $("studentGreeting").textContent = isSimulation
      ? `Olá, ${state.studentName}. Leia as regras do simulado.`
      : `Olá, ${state.studentName}. Leia as regras da prova.`;
    $("examLabel").textContent = state.examTitle ? ` — ${state.examTitle}` : "";
    $("appTitle").textContent = isSimulation ? "Modo Simulado — Técnico em Informática" : (cfg.appTitle || "Modo Prova");
    $("btnStart").textContent = isSimulation ? "Iniciar simulado" : "Iniciar avaliação";
    $("btnSubmit").textContent = isSimulation ? "Finalizar simulado" : "Finalizar prova";
    $("submitTitle").textContent = isSimulation ? "Conferir antes de finalizar o simulado" : "Conferir antes de finalizar";
    $("ruleDuration").textContent = state.durationMinutes == null
      ? "Sem limite"
      : state.durationMinutes + " min";
    $("ruleQuestionCount").textContent = String(state.questions.length);
    $("ruleMaxOccurrences").textContent = String(state.maxOccurrences);
    $("acceptRules").checked = false;
    $("btnStart").disabled = true;
  }

  async function beginExam() {
    $("btnStart").disabled = true;
    try {
      await requestFullscreen();
      const payload = await rpc("begin_attempt", { p_session_token: state.sessionToken });
      state.startedAt = payload.started_at;
      state.endsAt = payload.ends_at;
      state.status = payload.status;
      state.occurrences = payload.occurrences || state.occurrences;
      state.active = true;
      renderExam();
      showScreen("screenExam");
      startTimer();
    } catch (err) {
      setMessage($("ruleMessage"), "Não foi possível iniciar a atividade. Tente novamente.", "error");
      $("btnStart").disabled = false;
    }
  }

  function renderExam() {
    $("btnExamHelp").classList.toggle("hidden",!state.supervised);
    $("studentName").textContent = state.studentName || "—";
    $("occurrenceCount").textContent = state.occurrences;
    $("occurrenceMax").textContent = state.maxOccurrences;
    buildQuestionNav();
    renderQuestion();
  }

  function buildQuestionNav() {
    const nav = $("questionNav");
    nav.textContent = "";
    state.questions.forEach((q, i) => {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "qnav";
      b.textContent = i + 1;
      b.addEventListener("click", () => {
        state.index = i;
        renderQuestion();
      });
      nav.appendChild(b);
    });
    refreshQuestionNav();
  }

  function isQuestionAnswered(q) {
    const ans = state.answers[q.id];
    if (!ans) return false;
    if (q.type === "objective") return ans.value !== undefined && ans.value !== "";
    return ans.text !== undefined && ans.text.trim() !== "";
  }

  function refreshQuestionNav() {
    document.querySelectorAll(".qnav").forEach((b, i) => {
      const q = state.questions[i];
      b.classList.toggle("current", i === state.index);
      b.classList.toggle("answered", isQuestionAnswered(q));
      b.classList.toggle("review", !!state.review[q.id]);
    });
  }

  function renderQuestion() {
    const q = state.questions[state.index];
    if (!q) return;
    $("questionNumber").textContent = `Questão ${state.index + 1} de ${state.questions.length}`;
    $("questionStem").textContent = q.stem;
    $("markReview").checked = !!state.review[q.id];
    $("btnPrev").disabled = state.index === 0;
    $("btnNext").disabled = state.index === state.questions.length - 1;

    const area = $("answerArea");
    area.textContent = "";
    const current = state.answers[q.id] || {};

    if (q.type === "objective") {
      q.options.forEach(opt => {
        const label = document.createElement("label");
        label.className = "option";
        const input = document.createElement("input");
        input.type = "radio";
        input.name = `q-${q.id}`;
        input.value = opt.key;
        input.checked = current.value === opt.key;
        input.addEventListener("change", () => {
          if(state.submitting || !state.active)return;
          state.answers[q.id] = { value: opt.key };
          queueSave(q.id);
          refreshQuestionNav();
        });
        const span = document.createElement("span");
        span.textContent = `${opt.key}) ${opt.text}`;
        label.append(input, span);
        area.appendChild(label);
      });
    } else {
      const textarea = document.createElement("textarea");
      textarea.rows = 8;
      textarea.placeholder = "Digite sua resposta…";
      textarea.value = current.text || "";
      let timer = null;
      textarea.addEventListener("input", () => {
        if(state.submitting || !state.active)return;
        state.answers[q.id] = { text: textarea.value };
        saveAnswerCache();
        cachePending(q.id);
        refreshQuestionNav();
        $("saveStatus").textContent = "Salvando…";
        clearTimeout(timer);
        timer = setTimeout(() => queueSave(q.id), 500);
      });
      area.appendChild(textarea);
    }

    refreshQuestionNav();
    $("saveStatus").textContent = "Resposta salva automaticamente quando alterada.";
  }

  function cachePending(qid) {
    state.pendingSync[qid] = state.answers[qid];
    localStorage.setItem(`${ANSWER_CACHE_KEY}:pending`, JSON.stringify(state.pendingSync));
  }

  async function queueSave(qid) {
    if(!state.active || state.submitting)return;
    saveAnswerCache();
    cachePending(qid);
    if(!navigator.onLine){
      $("saveStatus").textContent="Sem conexão: resposta guardada neste computador.";
      return;
    }
    // Apenas uma gravação por questão por vez. Se o aluno alterar a resposta
    // durante o envio, o laço persiste a versão mais recente antes de encerrar.
    if(inFlightAnswerSaves.has(qid))return inFlightAnswerSaves.get(qid);
    const task=(async()=>{
      while(state.pendingSync[qid] && state.active){
        const answer=state.pendingSync[qid];
        try{
          await rpc("save_answer",{
            p_session_token:state.sessionToken,p_question_id:qid,p_answer:answer
          });
          if(JSON.stringify(state.pendingSync[qid])===JSON.stringify(answer)){
            delete state.pendingSync[qid];
          }
          localStorage.setItem(`${ANSWER_CACHE_KEY}:pending`,JSON.stringify(state.pendingSync));
          $("saveStatus").textContent="Resposta salva.";
        }catch{
          $("saveStatus").textContent="Resposta guardada localmente; aguardando sincronização.";
          return;
        }
      }
    })();
    inFlightAnswerSaves.set(qid,task);
    try{await task;}finally{inFlightAnswerSaves.delete(qid);}
  }

  async function flushPendingAnswers() {
    // Aguarda gravações iniciadas pelo evento change/input antes de finalizar.
    await Promise.allSettled([...inFlightAnswerSaves.values()]);
    try{
      const cached=JSON.parse(localStorage.getItem(`${ANSWER_CACHE_KEY}:pending`)||"{}");
      state.pendingSync={...cached,...state.pendingSync};
    }catch{}
    if(!navigator.onLine || !state.sessionToken)return Object.keys(state.pendingSync).length===0 && navigator.onLine;
    for(const [qid,answer] of Object.entries(state.pendingSync)){
      try{
        await rpc("save_answer",{
          p_session_token:state.sessionToken,p_question_id:qid,p_answer:answer
        });
        if(JSON.stringify(state.pendingSync[qid])===JSON.stringify(answer)){
          delete state.pendingSync[qid];
        }
      }catch{
        // Jamais remover da fila uma resposta cuja confirmação falhou.
      }
    }
    localStorage.setItem(`${ANSWER_CACHE_KEY}:pending`,JSON.stringify(state.pendingSync));
    return Object.keys(state.pendingSync).length===0;
  }

  // Sincroniza regras mutáveis do servidor sem refazer o login ou a tentativa.
  // A referência do cronômetro continua sendo o started_at original.
  async function syncLiveDeadline() {
    const result=await rpc("student_exam_heartbeat",{
      p_session_token:state.sessionToken,p_position:state.index+1
    });
    if(!result?.ok)throw new Error("Não foi possível verificar o prazo.");
    if(Object.prototype.hasOwnProperty.call(result,"ends_at"))
      state.endsAt=result.ends_at||null;
    if(Object.prototype.hasOwnProperty.call(result,"duration_minutes"))
      state.durationMinutes=result.duration_minutes;
    if(Number.isInteger(result.max_occurrences)){
      state.maxOccurrences=result.max_occurrences;
      $("occurrenceMax").textContent=state.maxOccurrences;
    }
    if(!state.endsAt)$("timer").classList.add("hidden");
    else $("timer").classList.remove("hidden");
    return result;
  }

  function startTimer() {
    const timerEl = $("timer");
    if (!state.endsAt) {
      // Avaliação configurada sem limite: não há cronômetro nem expiração automática.
      timerEl.classList.add("hidden");
      return;
    }
    timerEl.classList.remove("hidden");

    const tick = async () => {
      if (!state.active || !state.endsAt) return;
      const remaining = new Date(state.endsAt).getTime() - Date.now();
      if (remaining <= 0) {
        timerEl.textContent = "Verificando prazo…";
        // Um professor pode ter concedido mais minutos enquanto este aluno
        // respondia. Nunca encerrar apenas pelo horário mantido no navegador.
        try{
          const actual=await syncLiveDeadline();
          if(actual.status==="in_progress" &&
              (!state.endsAt || new Date(state.endsAt).getTime()>Date.now())){
            if(state.endsAt)setTimeout(tick,500);
            return;
          }
        }catch{
          // Sem rede, não finalizar prematuramente. O servidor controla a
          // expiração real e retomará quando a conexão voltar.
          setTimeout(tick,5000);return;
        }
        await submitExam("time_expired", true);
        return;
      }
      const totalSec = Math.ceil(remaining / 1000);
      const min = Math.floor(totalSec / 60);
      const sec = totalSec % 60;
      timerEl.textContent = `${String(min).padStart(2, "0")}:${String(sec).padStart(2, "0")}`;
      timerEl.classList.toggle("danger-text", remaining <= 5 * 60 * 1000);
      setTimeout(tick, 500);
    };
    tick();
  }

  async function recordViolation(type) {
    if (!state.active || state.submitting) return;

    const now = Date.now();
    // Evita contar duas vezes o mesmo gesto (ex.: trocar aba também pode sair do fullscreen).
    if (now - state.lastViolationAt < 1500) return;
    state.lastViolationAt = now;
    state.lastViolationType = type;

    try {
      const q = state.questions[state.index];
      const payload = await rpc("record_violation", {
        p_session_token: state.sessionToken,
        p_event_type: type,
        p_question_id: q?.id || null,
        p_details: {
          visibility: document.visibilityState,
          fullscreen: isFullscreen(),
          index: state.index + 1
        }
      });
      state.occurrences = payload.occurrences;
      $("occurrenceCount").textContent = state.occurrences;
      showViolationToast(`Ocorrência registrada: ${state.occurrences}/${state.maxOccurrences}`);

      if (payload.status === "auto_submitted") {
        state.active = false;
        state.status=payload.status;
        await finishAfterSubmission(state.assessmentMode === "simulation"
          ? "O simulado foi encerrado automaticamente após atingir o limite de ocorrências."
          : "A avaliação foi encerrada automaticamente após atingir o limite de ocorrências.");
      }
    } catch {
      showViolationToast("A ocorrência não pôde ser enviada agora; ela será registrada localmente.");
      const localEvents = JSON.parse(localStorage.getItem(`${ANSWER_CACHE_KEY}:events`) || "[]");
      localEvents.push({ type, at: new Date().toISOString(), question_id: state.questions[state.index]?.id || null });
      localStorage.setItem(`${ANSWER_CACHE_KEY}:events`, JSON.stringify(localEvents));
    }
  }

  function showViolationToast(text) {
    const t = $("violationToast");
    t.textContent = text;
    t.classList.remove("hidden");
    setTimeout(() => t.classList.add("hidden"), 3500);
  }

  function openSubmitConfirmation() {
    if (!state.active || state.submitting) return;

    const unanswered = [];
    const markedReview = [];

    state.questions.forEach((q, i) => {
      if (!isQuestionAnswered(q)) unanswered.push(i + 1);
      if (state.review[q.id]) markedReview.push(i + 1);
    });

    const warnings = $("submitWarnings");
    warnings.textContent = "";

    const summaryParts = [];
    summaryParts.push(`${state.questions.length - unanswered.length} de ${state.questions.length} questão(ões) respondida(s).`);
    if (markedReview.length) {
      summaryParts.push(`${markedReview.length} marcada(s) para revisão.`);
    }
    $("submitSummary").textContent = summaryParts.join(" ");

    if (markedReview.length) {
      const box = document.createElement("div");
      box.className = "submit-warning";
      const strong = document.createElement("strong");
      strong.textContent = "Questões marcadas para revisão:";
      const p = document.createElement("p");
      p.textContent = markedReview.join(", ");
      box.append(strong, p);
      warnings.appendChild(box);
    }

    if (unanswered.length) {
      const box = document.createElement("div");
      box.className = "submit-warning danger-warning";
      const strong = document.createElement("strong");
      strong.textContent = "Questões sem resposta:";
      const p = document.createElement("p");
      p.textContent = unanswered.join(", ");
      box.append(strong, p);
      warnings.appendChild(box);
    }

    const hasWarnings = markedReview.length > 0 || unanswered.length > 0;
    $("btnConfirmSubmit").textContent = hasWarnings ? "Finalizar mesmo assim" : "Confirmar finalização";
    $("submitOverlay").classList.remove("hidden");
  }

  function closeSubmitConfirmation() {
    $("submitOverlay").classList.add("hidden");
  }


  function renderSimulationResult(data) {
    const area = $("simulationResult");
    area.textContent = "";
    if (!data) {
      area.classList.add("hidden");
      return;
    }

    area.classList.remove("hidden");

    const released=data.review_released!==false;
    const isExam=state.assessmentMode==="exam";
    // A nota é exibida imediatamente após a finalização confirmada, mesmo
    // quando o professor ainda não liberou o gabarito.
    if(data.score!=null && data.max_score!=null){
      const percentage=data.percentage!=null ? Number(data.percentage)
        :Number(data.max_score)>0 ? Number(data.score)/Number(data.max_score)*100 : 0;
      const score=document.createElement("p");
      score.className="result-score";
      score.textContent=`Resultado: ${window.ModoProvaGrades.display(data.score,data.max_score)} • ${percentage.toFixed(1)}% da pontuação`;
      area.appendChild(score);
    }else if(isExam){
      const pending=document.createElement("p");
      pending.className="field-help";
      pending.textContent="Consultando sua nota no servidor. A tentativa já foi finalizada.";
      area.appendChild(pending);
    }
    if(!released){
      const notice=document.createElement("p");
      notice.className="field-help";
      notice.textContent="Confira abaixo suas respostas. A nota já está disponível; o gabarito e as explicações aparecerão quando o professor liberar a correção. Não é possível alterar a tentativa finalizada.";
      area.appendChild(notice);
    }

    // A prova e o simulado usam bancos independentes. Neste simulado de revisão,
    // as questões têm cinco posições consecutivas por disciplina. O resumo utiliza
    // a posição persistida no banco, mesmo quando a ordem da prova é embaralhada.
    if (!isExam && cfg.examSlug === "simulado-4bim-1b-2026" && (data.questions || []).length === 20) {
      const subjects = [
        { title: "Lógica de Programação", from: 1, to: 5 },
        { title: "HTML/CSS", from: 6, to: 10 },
        { title: "Arquitetura e Manutenção", from: 11, to: 15 },
        { title: "Planejamento de Carreira e IA", from: 16, to: 20 }
      ];
      const grouped = subjects.map(subject => {
        const questions = data.questions.filter(q => q.position >= subject.from && q.position <= subject.to);
        return { ...subject, count: questions.length, correct: questions.filter(q => q.is_correct).length };
      });
      if (grouped.every(group => group.count === 5)) {
        const h = document.createElement("h2");
        h.textContent = "Seu desempenho por disciplina";
        area.appendChild(h);
        const list = document.createElement("ul");
        list.className = "result-subjects";
        grouped.forEach(group => {
          const item = document.createElement("li");
          const nextStep = group.correct <= 2
            ? "Retome os exemplos dos slides e refaça os exercícios."
            : (group.correct <= 4 ? "Revise as questões que errou." : "Continue praticando novos exemplos.");
          item.textContent = `${group.title}: ${group.correct}/5 acertos — ${nextStep}`;
          list.appendChild(item);
        });
        area.appendChild(list);
      }
    }

    (data.questions || []).forEach((q, idx) => {
      const box = document.createElement("div");
      box.className = "result-question";

      const h = document.createElement("strong");
      h.textContent = `${idx + 1}. ${q.stem}`;

      const chosen = q.answer?.value || "Sem resposta";
      const answer = document.createElement("p");
      answer.className = released
        ? (q.is_correct ? "result-ok" : "result-bad") : "muted";
      answer.textContent = released
        ? `Sua resposta: ${chosen} • Gabarito: ${q.correct_answer}`
        : `Sua resposta registrada: ${chosen}`;
      box.append(h,answer);
      if(q.annulled){
        const annulled=document.createElement("p");
        annulled.className="result-ok";
        annulled.textContent="Questão anulada: pontuação integral concedida a todos.";
        box.appendChild(annulled);
      }
      if(released){
        const correctOption = (q.options || []).find(o => o.key === q.correct_answer);
        const explanation = document.createElement("p");
        explanation.textContent = correctOption
          ? `Alternativa correta: ${q.correct_answer}) ${correctOption.text}`
          : `Alternativa correta: ${q.correct_answer}`;
        box.appendChild(explanation);
        if (q.explanation) {
          const rationale = document.createElement("p");
          rationale.className = "result-rationale";
          rationale.textContent = `Por quê? ${q.explanation}`;
          box.appendChild(rationale);
        }
      }
      area.appendChild(box);
    });
  }

  function ownAnswersPreview(result=null){
    // Os dados de resultado vêm exclusivamente de uma submissão confirmada
    // pelo servidor. Nunca inferir a nota das respostas do navegador.
    return {
      review_released:false,
      score:result?.score??null,
      max_score:result?.max_score??null,
      questions:state.questions.map((q,i)=>({
        position:i+1,stem:q.stem,options:q.options,
        answer:state.answers[q.id]||{}
      }))
    };
  }

  async function finishAfterSubmission(message, submissionResult=null) {
    rememberPendingReview();
    const isExam=state.assessmentMode==="exam";
    // Exibir imediatamente a nota da resposta de submit_attempt, sem
    // aguardar uma segunda consulta (importante na rede da escola).
    if(isExam)finishUi(message,ownAnswersPreview(submissionResult));
    let reviewData=null;
    try{
      reviewData=isExam
        ?await rpc("student_exam_review",{p_session_token:state.sessionToken})
        :await rpc("simulation_result",{p_session_token:state.sessionToken});
    }catch{
      // A prova já foi finalizada no servidor e a nota da submissão
      // continua visível. O aluno pode tentar consultar o resultado novamente.
    }
    if(!isExam){
      finishUi(message,reviewData);
      return;
    }
    // Não substituir o conteúdo do pátio se o aluno já concluiu a revisão.
    if(reviewData && !$("screenFinished").classList.contains("hidden")){
      renderSimulationResult(reviewData);
      $("btnRefreshExamReview").classList.toggle("hidden",
        reviewData.review_released!==false);
    }
  }

  async function openFinishedReview(){
    const lobbyToken=window.ModeProva.lobbyBridge?.reviewToken?.();
    if(!lobbyToken)return;
    const btn=$("lobbyReviewButton");
    btn.disabled=true;
    try{
      const review=await rpc("student_exam_review",{p_lobby_token:lobbyToken});
      state.supervised=true;
      state.assessmentMode=review.assessment_mode||"exam";
      state.active=false;
      window.ModeProva.lobbyBridge?.pauseForReview?.();
      finishUi("Sua avaliação foi concluída. Confira suas respostas antes de voltar ao pátio.",review);
    }catch(err){
      $("lobbyConnection").textContent=err.message||"Não foi possível recuperar a revisão. Tente novamente.";
    }finally{
      btn.disabled=false;
    }
  }

  async function submitExam(reason = "submitted", automatic = false) {
    if (state.submitting || !state.active) return;
    closeSubmitConfirmation();
    state.submitting = true;
    try {
      // Expiração não aguarda gravações locais: o servidor bloqueia respostas após o prazo.
      if(reason!=="time_expired" && !await flushPendingAnswers()){
        showViolationToast("Há respostas ainda não sincronizadas. Não finalize agora: verifique a conexão e tente novamente.");
        return;
      }
      const payload = await rpc("submit_attempt", {
        p_session_token: state.sessionToken,
        p_reason: reason
      });
      state.active = false;
      state.status = payload.status;
      await finishAfterSubmission(reason === "time_expired"
        ? (state.assessmentMode === "simulation" ? "O tempo do simulado terminou e as respostas foram enviadas." : "O tempo da avaliação terminou e as respostas foram enviadas.")
        : (state.assessmentMode === "simulation" ? "Simulado finalizado. Confira seu resultado abaixo." : "Suas respostas foram enviadas. Confira sua nota e revise a prova abaixo."),payload);
    } catch {
      if(reason==="time_expired" && automatic){
        try{
          // Proteção de corrida: uma prorrogação pode ocorrer entre a leitura
          // do cronômetro e a chamada de finalização.
          const current=await syncLiveDeadline();
          if(current.status==="in_progress" &&
             (!state.endsAt || new Date(state.endsAt).getTime()>Date.now())){
            showViolationToast("O prazo foi atualizado pelo professor. Continue a avaliação.");
            // Não recomeçar a contagem: usa o novo fim e o início original.
            setTimeout(startTimer,0);
            return;
          }
        }catch{ /* Uma falha de conexão não perde respostas. */ }
        showViolationToast("Confirmando o encerramento com o servidor. Suas respostas continuam preservadas.");
        setTimeout(()=>{
          if(state.active && !state.submitting)submitExam("time_expired",true);
        },5000);
      }else{
        showViolationToast("Não foi possível enviar a prova agora. Verifique a conexão e tente novamente.");
      }
    } finally {
      state.submitting = false;
    }
  }

  async function flushLocalEvents() {
    if (!state.sessionToken || !navigator.onLine) return;
    let events = [];
    try { events = JSON.parse(localStorage.getItem(`${ANSWER_CACHE_KEY}:events`) || "[]"); } catch {}
    if (!events.length) return;
    const remaining = [];
    for (const e of events) {
      try {
        await rpc("record_violation", {
          p_session_token: state.sessionToken,
          p_event_type: e.type,
          p_question_id: e.question_id,
          p_details: { recovered_offline_event: true, original_at: e.at }
        });
      } catch { remaining.push(e); }
    }
    localStorage.setItem(`${ANSWER_CACHE_KEY}:events`, JSON.stringify(remaining));
  }

  function finishUi(message, simulationData = null) {
    $("timer").classList.add("hidden");
    $("finishedMessage").textContent = message;
    $("finishedHeading").textContent = state.assessmentMode === "simulation" ? "Simulado finalizado" : "Avaliação finalizada";
    $("finishedInstruction").textContent = state.supervised
      ? "Confira as respostas e depois retorne à sala para aguardar seus colegas."
      : "Confira as respostas antes de encerrar. Se necessário, chame o professor.";
    $("btnReturnLobby").classList.toggle("hidden",!state.supervised||isTeacherPreview);
    $("btnReturnLobby").textContent="Concluir revisão e voltar à sala de espera";
    $("btnExitRecoveredReview").classList.toggle("hidden",!state.recoveryToken);
    $("postExamMessage").textContent="";
    renderSimulationResult(simulationData);
    $("btnRefreshExamReview").classList.toggle("hidden",
      state.assessmentMode!=="exam"||simulationData?.review_released===true);
    $("btnRefreshExamReview").textContent=
      simulationData?.score==null?"Verificar resultado":"Verificar liberação da correção";
    $("fullscreenOverlay").classList.add("hidden");
    $("submitOverlay").classList.add("hidden");
    showScreen("screenFinished");
    clearSessionCache();
    sessionStorage.removeItem("modoProva:supervised:" + cfg.examSlug);
    document.exitFullscreen?.().catch(() => {});
  }

  function installSecurityHandlers() {
    ["copy", "cut", "paste", "contextmenu", "dragstart", "selectstart"].forEach(eventName => {
      document.addEventListener(eventName, e => {
        if (!state.active) return;
        const target = e.target;
        if (eventName === "selectstart" && target?.tagName === "TEXTAREA") return;
        e.preventDefault();
      });
    });

    document.addEventListener("keydown", e => {
      if (!state.active) return;
      const k = e.key.toLowerCase();
      const blockedCtrl = e.ctrlKey && ["c","v","x","p","s","u","l","r"].includes(k);
      const blockedDev = e.key === "F12" || (e.ctrlKey && e.shiftKey && ["i","j","c"].includes(k));
      if (blockedCtrl || blockedDev) {
        e.preventDefault();
        showViolationToast("Atalho desabilitado durante a avaliação.");
      }
    }, true);

    document.addEventListener("visibilitychange", () => {
      if (state.active && document.visibilityState === "hidden") {
        recordViolation("visibility_hidden");
      }
    });

    document.addEventListener("fullscreenchange", () => {
      if (!state.active || state.submitting) return;
      if (!isFullscreen()) {
        $("fullscreenOverlay").classList.remove("hidden");
        recordViolation("fullscreen_exit");
      } else {
        $("fullscreenOverlay").classList.add("hidden");
      }
    });

    window.addEventListener("beforeunload", e => {
      if (!state.active) return;
      e.preventDefault();
      e.returnValue = "";
    });
  }

  // Heartbeat é apenas presença; não grava respostas nem interfere no cronômetro.
  // Em rede compartilhada, evita solicitações simultâneas se uma anterior demorar.
  let heartbeatInFlight=false;
  function installUiHandlers() {
    const isSimulado = cfg.examSlug === "simulado-4bim-1b-2026";
    $("appTitle").textContent = isSimulado
      ? "Modo Simulado — Técnico em Informática"
      : (cfg.appTitle || "Modo Prova");
    $("loginHeading").textContent = isSimulado ? "Simulado" : "Avaliação";
    document.title = isSimulado ? "Modo Simulado — 4º Bimestre" : "Modo Prova";
    setConnectionBadge($("connectionBadge"));
    environmentChecks();

    // Com aproximadamente 30 alunos, 15 s mantém a presença atualizada
    // dentro da janela do monitoramento (25 s) e reduz o número de pings.
    if (!window.ModeProva.teacherPreview) setInterval(async () => {
      if (!state.active || !state.sessionToken || !navigator.onLine ||
          document.hidden || heartbeatInFlight) return;
      heartbeatInFlight=true;
      try {
        await syncLiveDeadline();
      } catch {
        // Uma queda de conexão não registra ocorrência nem invalida respostas.
      } finally {
        heartbeatInFlight=false;
      }
    }, 15000);

    $("btnExamHelp").addEventListener("click",async()=>{
      if(!state.active || !state.supervised)return;
      const btn=$("btnExamHelp");btn.disabled=true;
      try{
        const r=await rpc("student_exam_help",{
          p_session_token:state.sessionToken,p_request:!state.helpPending
        });
        state.helpPending=!!r.help_pending;
        btn.textContent=state.helpPending?"Cancelar pedido de ajuda":"Pedir ajuda ao professor";
        showViolationToast(state.helpPending
          ?"Pedido de ajuda enviado ao professor."
          :"Pedido de ajuda cancelado.");
      }catch{
        showViolationToast("Não foi possível enviar o pedido. Verifique a conexão.");
      }finally{btn.disabled=false;}
    });

    $("btnEnter").addEventListener("click", enterWithName);
    $("btnRequestReviewRecovery").classList.toggle("hidden",isTeacherPreview);
    $("btnRequestReviewRecovery").disabled=isTeacherPreview;
    $("btnRequestReviewRecovery").addEventListener("click",requestRecoveryReview);
    $("btnCheckReviewRecovery").addEventListener("click",checkRecoveryAuthorization);
    $("btnCancelReviewRecovery").addEventListener("click",cancelRecoveryWaiting);
    $("studentNameInput").addEventListener("keydown", e => {
      if (e.key === "Enter") enterWithName();
    });

    $("acceptRules").addEventListener("change", () => {
      $("btnStart").disabled = !$("acceptRules").checked;
    });
    $("btnStart").addEventListener("click", beginExam);

    $("btnPrev").addEventListener("click", () => {
      if (state.index > 0) { state.index--; renderQuestion(); }
    });
    $("btnNext").addEventListener("click", () => {
      if (state.index < state.questions.length - 1) { state.index++; renderQuestion(); }
    });

    $("markReview").addEventListener("change", async e => {
      const q = state.questions[state.index];
      if (!q) return;
      const marked = e.target.checked;
      state.review[q.id] = marked;
      localStorage.setItem(`${ANSWER_CACHE_KEY}:review`, JSON.stringify(state.review));
      refreshQuestionNav();
      try {
        await rpc("save_review_flag", {
          p_session_token: state.sessionToken,
          p_question_id: q.id,
          p_marked: marked
        });
      } catch {
        showViolationToast("A marcação de revisão foi salva neste computador e será mantida enquanto esta sessão estiver disponível.");
      }
    });

    $("btnSubmit").addEventListener("click", openSubmitConfirmation);
    $("btnCancelSubmit").addEventListener("click", closeSubmitConfirmation);
    $("btnConfirmSubmit").addEventListener("click", () => submitExam("submitted", false));
    $("btnReturnFullscreen").addEventListener("click", requestFullscreen);
    window.ModeProva.openFinishedReview=openFinishedReview;
    $("btnRefreshExamReview").addEventListener("click",async()=>{
      const btn=$("btnRefreshExamReview");
      btn.disabled=true;
      try{
        const token=window.ModeProva.lobbyBridge?.reviewToken?.();
        const args=state.recoveryToken
          ?{p_request_token:state.recoveryToken}
          :token?{p_lobby_token:token}
          :state.sessionToken?{p_session_token:state.sessionToken}:null;
        if(!args)throw new Error("Sessão de revisão indisponível.");
        const review=await rpc(state.recoveryToken
          ?"student_review_recovery_access":"student_exam_review",args);
        renderSimulationResult(review);
        btn.classList.toggle("hidden",review.review_released===true);
        btn.textContent=review.score==null?"Verificar resultado":"Verificar liberação da correção";
        $("postExamMessage").textContent=review.review_released
          ?"Correção liberada pelo professor.":"O professor ainda não liberou o gabarito.";
      }catch(err){
        $("postExamMessage").textContent=err.message||"Não foi possível atualizar a revisão.";
      }finally{btn.disabled=false;}
    });
    $("btnExitRecoveredReview").addEventListener("click",()=>{
      stopRecoveryPolling();
      storeRecoveryToken(null);
      state.recoveryToken=null;
      $("studentNameInput").value="";
      $("reviewRecoveryWaiting").classList.add("hidden");
      $("btnRequestReviewRecovery").disabled=isTeacherPreview;
      setMessage($("loginMessage"),"Consulta encerrada. Você pode sair da aplicação.","info");
      showScreen("screenLogin");
    });
    $("btnReturnLobby").addEventListener("click",async()=>{
      const btn=$("btnReturnLobby");
      if(btn.disabled||!state.supervised)return;
      btn.disabled=true;
      $("postExamMessage").textContent="Confirmando finalização e reabrindo a sala…";
      try{
        const returned=await window.ModeProva.lobbyBridge?.returnCompleted();
        if(!returned)throw new Error("A sessão da sala não foi encontrada neste navegador.");
        state.active=false;
        clearPendingReview();
        showScreen("screenLobby");
      }catch(err){
        $("postExamMessage").textContent=err.message||"Não foi possível voltar à sala. Chame o professor.";
        btn.disabled=false;
      }
    });

    window.addEventListener("online", async () => {
      environmentChecks();
      await flushPendingAnswers();
      await flushLocalEvents();
    });
    window.addEventListener("offline", environmentChecks);
    window.addEventListener("resize", environmentChecks);
  }

  async function resumePendingReview(){
    if(isTeacherPreview)return false;
    let pending=null;
    try{pending=JSON.parse(sessionStorage.getItem(PENDING_REVIEW_KEY)||"null");}
    catch{return false;}
    if(!pending?.sessionToken)return false;
    try{
      // O servidor exige token privado e tentativa finalizada. A recuperação
      // nunca reabre tentativas nem consulta o resultado de outro estudante.
      const review=await rpc("student_exam_review",{
        p_session_token:pending.sessionToken
      });
      state.sessionToken=pending.sessionToken;
      state.assessmentMode=review.assessment_mode||pending.assessmentMode||"exam";
      state.supervised=true;
      state.status=review.status;
      state.active=false;
      finishUi("Avaliação já finalizada. Confira seu resultado abaixo.",review);
      return true;
    }catch{
      // Com rede indisponível, a sala de espera oferece a revisão ao reconectar.
      return false;
    }
  }

  async function boot() {
    installUiHandlers();
    installSecurityHandlers();
    try {
      const resumed = await tryResume();
      if (!resumed) {
        const pendingReview=await resumePendingReview();
        if(pendingReview)return;
        if(await resumeRecoveryReview())return;
        const completed=await window.ModeProva.lobbyBridge?.resumeCompleted?.().catch(()=>false);
        if(completed){showScreen("screenLobby");return;}
        const waiting = await window.ModeProva.lobbyBridge?.resume(payload => {
          hydrate(payload);
          renderRules();
          showScreen("screenRules");
        });
        showScreen(waiting ? (state.sessionToken?"screenRules":"screenLobby") : "screenLogin");
      }
    } catch (err) {
      showScreen("screenLogin");
      setMessage($("loginMessage"), err.message, "error");
    }
  }

  boot();
})();
