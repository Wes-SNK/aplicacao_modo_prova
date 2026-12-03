const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const read=path=>fs.readFileSync(path,"utf8");
const sql=read("migrations/022_historico_notas_imutavel.sql");
const student=read("student.js");
const teacher=read("professor.js");
const panel=read("professor-shell.html");

test("histórico é permanente e sobrevive à exclusão da tentativa original",()=>{
 assert.match(sql,/CREATE TABLE public\.grade_history/);
 assert.match(sql,/attempt_id uuid NOT NULL UNIQUE/);
 assert.match(sql,/CREATE TRIGGER grade_history_protect_attempt/);
 assert.match(sql,/TG_OP='DELETE'/);
 assert.match(sql,/PERFORM public\._archive_final_grade\(OLD\.id\)/);
 assert.match(sql,/SELECT public\._archive_final_grade\(id\) FROM public\.attempts/);
 assert.doesNotMatch(sql,/DELETE FROM public\.grade_history/);
});
test("finalizações repetidas usam um único histórico por tentativa",()=>{
 assert.match(sql,/ON CONFLICT \(attempt_id\) DO NOTHING/);
 assert.match(sql,/CREATE TRIGGER grade_history_after_finalize/);
 assert.match(sql,/WHERE session_token=p_session_token FOR UPDATE/);
 assert.match(sql,/IF a\.status IN \('submitted','auto_submitted'\) THEN/);
 assert.match(sql,/RETURN jsonb_build_object\('status',a\.status,'submitted_at',a\.submitted_at/);
});
test("nota final não pode ser recalculada e histórico é protegido",()=>{
 assert.match(sql,/Nota finalizada não pode ser recalculada/);
 assert.match(sql,/REVOKE ALL ON FUNCTION public\._grade_attempt\(uuid\)/);
 assert.match(sql,/CREATE TRIGGER grade_history_immutable/);
 assert.match(sql,/ENABLE ROW LEVEL SECURITY/);
 assert.match(sql,/REVOKE ALL ON public\.grade_history FROM PUBLIC,anon,authenticated/);
});
test("respostas são serializadas com envio e sincronizadas pelo navegador",()=>{
 assert.match(sql,/CREATE OR REPLACE FUNCTION public\.save_answer/);
 assert.match(sql,/WHERE session_token=p_session_token FOR UPDATE/);
 assert.match(student,/inFlightAnswerSaves/);
 assert.match(student,/await Promise\.allSettled\(\[\.\.\.inFlightAnswerSaves\.values\(\)\]\)/);
 assert.match(student,/reason!=="time_expired" && !await flushPendingAnswers\(\)/);
 assert.match(student,/Não finalize agora/);
 assert.match(student,/cachePending\(q\.id\)/);
});
test("painel mostra e exporta todas as notas, não apenas a tentativa atual",()=>{
 assert.match(sql,/'grade_history',hist/);
 assert.match(panel,/id="gradeHistoryTable"/);
 assert.match(panel,/id="btnExportGradeHistory"/);
 assert.match(teacher,/function renderGradeHistory\(history\)/);
 assert.match(teacher,/function exportGradeHistoryCsv\(\)/);
 assert.match(teacher,/dashboardData\.grade_history/);
});

test("histórico identifica avaliação original na tabela e no CSV sem alterar notas",()=>{
 const rpc=read("migrations/033_identificacao_avaliacao_historico.sql");
 assert.match(sql,/exam_slug text NOT NULL/);
 assert.match(sql,/exam_title text NOT NULL/);
 assert.match(rpc,/'exam_title',h\.exam_title,'exam_slug',h\.exam_slug/);
 assert.match(rpc,/FROM public\.grade_history h WHERE h\.exam_id=e\.id/);
 assert.match(panel,/<th>Avaliação<\/th>/);
 assert.match(teacher,/item\.exam_title\|\|item\.exam_slug/);
 assert.match(teacher,/"Avaliação","Identificador da avaliação"/);
 assert.match(teacher,/h\.exam_title\|\|"",h\.exam_slug\|\|""/);
 assert.match(teacher,/ModoProvaGrades\.display\(item\.score,item\.max_score\)/);
 assert.match(teacher,/ModoProvaGrades\.toTen\(h\.score,h\.max_score\)/);
});
