// Verificação estática das integrações da prorrogação em tempo real.
// A regra de negócio e a imutabilidade são testadas em PostgreSQL (038).
const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=file=>fs.readFileSync(path.join(__dirname,"..",file),"utf8");
const teacher=read("professor.js");
const student=read("student.js");
const shell=read("professor-shell.html");
const migration=read("migrations/038_prorrogacao_avaliacao_em_andamento.sql");

test("Painel e configurações oferecem controle explícito de acréscimo",()=>{
 for(const id of ["quickExtendMinutes","btnQuickExtendTime","quickExtendMessage",
                  "settingsExtendMinutes","btnSettingsExtendTime","settingsExtendMessage"])
   assert.match(shell,new RegExp('id="'+id+'"'));
 assert.match(teacher,/teacher_extend_exam_time/);
 assert.match(teacher,/window\.confirm\(/);
 assert.match(teacher,/quickExtendBusy/);
 assert.match(shell,/horário original de início/);
});

test("Aluno consulta o prazo atual antes de vencer e recebe sincronismo periódico",()=>{
 assert.match(student,/async function syncLiveDeadline\(/);
 assert.match(student,/await syncLiveDeadline\(\)/);
 assert.match(student,/const actual=await syncLiveDeadline\(\)/);
 assert.match(student,/state\.endsAt=result\.ends_at\|\|null/);
 assert.match(student,/setInterval\(async \(\) =>/);
});

test("Servidor bloqueia vencimento antigo e não reinicia o horário original",()=>{
 assert.match(migration,/IF p_reason='time_expired' AND NOT v_expired THEN/);
 assert.match(migration,/exam_time_extensions/);
 assert.match(migration,/REVOKE ALL ON FUNCTION public\.teacher_extend_exam_time/);
 assert.doesNotMatch(migration,/UPDATE public\.attempts SET started_at/);
 assert.match(migration,/Não é permitido reduzir o prazo/);
});
