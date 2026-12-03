const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=p=>fs.readFileSync(path.resolve(__dirname,"..",p),"utf8");
const student=read("student.js");
const professor=read("professor.js");
const migration=read("migrations/041_recuperacao_revisao_autorizada.sql");
const teacherHtml=read("professor-shell.html");
test("Login oferece recuperação sem tentar iniciar nova prova",()=>{
 for(const p of ["index.html","preview-aluno.html"]){
  const html=read(p);
  for(const id of ["btnRequestReviewRecovery","reviewRecoveryWaiting",
   "reviewRecoveryMessage","btnCheckReviewRecovery","btnCancelReviewRecovery",
   "btnExitRecoveredReview"])assert.match(html,new RegExp('id="'+id+'"'));
  assert.match(html,/student\.js\?v=20261203-recuperacao-autorizada-1/);
 }
 assert.match(student,/student_review_recovery_request/);
 assert.match(student,/p_exam_slug:cfg\.examSlug,p_student_name:studentName/);
 assert.match(student,/student_review_recovery_status/);
 assert.match(student,/student_review_recovery_access/);
 assert.match(student,/recoveryPolling=setInterval\(checkRecoveryAuthorization,5000\)/);
 assert.match(student,/if\(await resumeRecoveryReview\(\)\)return;/);
});
test("A recuperação permanece em consulta; sem token da tentativa no navegador",()=>{
 const start=student.indexOf("  async function checkRecoveryAuthorization()");
 const end=student.indexOf("  async function requestRecoveryReview()",start);
 const code=student.slice(start,end);
 assert.match(code,/status\.status==="approved"/);
 assert.match(code,/state\.supervised=false/);
 assert.match(code,/state\.sessionToken=null/);
 assert.match(code,/state\.recoveryToken=current/);
 assert.match(code,/finishUi\(/);
 assert.doesNotMatch(code,/begin_attempt|student_lobby_enter|teacher_reset_attempt/);
 assert.match(student,/state\.recoveryToken\s*\?\{p_request_token:state\.recoveryToken\}/);
 assert.match(student,/clearPendingReview/);
 assert.match(migration,/RETURN public\.student_exam_review\(v_session_token,NULL\)/);
 assert.doesNotMatch(migration,/UPDATE public\.attempts SET/);
 assert.doesNotMatch(migration,/UPDATE public\.answers SET/);
});
test("Somente professor autenticado autoriza após confirmar identidade",()=>{
 for(const id of ["reviewRecoveryRequests","reviewRecoveryCount","reviewRecoveryTeacherMessage",
  "btnRefreshReviewRecovery"]) assert.match(teacherHtml,new RegExp('id="'+id+'"'));
 assert.match(teacherHtml,/Confirme presencialmente a identidade/);
 assert.match(professor,/teacher_review_recovery_list/);
 assert.match(professor,/teacher_review_recovery_decide/);
 assert.match(professor,/window\.confirm\(message\)/);
 assert.match(professor,/textContent=item\.student_name/);
 assert.match(migration,/IF auth\.uid\(\) IS NULL THEN RAISE EXCEPTION 'Acesso restrito ao professor'/);
 assert.match(migration,/REVOKE ALL ON FUNCTION public\.teacher_review_recovery_decide/);
 assert.match(migration,/REVOKE ALL ON public\.exam_review_recovery_requests/);
 assert.match(migration,/ALTER TABLE public\.exam_review_recovery_requests ENABLE ROW LEVEL SECURITY/);
 assert.match(migration,/r\.expires_at<=now\(\)/);
 assert.match(migration,/r\.decided_by IS NULL/);
});
test("Painel e sala recarregam scripts de recuperação sem cache antigo",()=>{
 const loader=read("teacher-pages.js");
 assert.match(loader,/appRevision="20261203-recuperacao-autorizada-1"/);
 for(const p of ["painel.html","sala-espera.html"]){
  const html=read(p);
  assert.match(html,/teacher-pages\.js\?rev=20261203-recuperacao-autorizada-1/);
 }
});
