-- 035: agenda no Supabase o encerramento de tentativas com duração vencida.
-- Banco e código não dependem de aba de aluno aberta. Execução a cada minuto.
-- A extensão e o agendamento não alteram notas nem tentativas por si sós.
CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;
GRANT USAGE ON SCHEMA cron TO postgres;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA cron TO postgres;
SELECT cron.schedule('modo_prova_finalizar_expiradas','* * * * *',
 'SELECT public._finalize_expired_attempts();');
