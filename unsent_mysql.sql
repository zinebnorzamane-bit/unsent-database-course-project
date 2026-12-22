-- Unsent database schema and synthetic sample data. Requires MySQL 8.0.16 or later.
-- This script drops and recreates unsent_db; run it only in a dedicated course or test environment.
DROP DATABASE IF EXISTS unsent_db;
CREATE DATABASE unsent_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE unsent_db;

CREATE TABLE account (
 account_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 email VARCHAR(254) NOT NULL UNIQUE,
 display_name VARCHAR(80) NOT NULL,
 account_role ENUM('user','moderator') NOT NULL DEFAULT 'user',
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 account_status ENUM('active','suspended','closed') NOT NULL DEFAULT 'active'
) ENGINE=InnoDB;
CREATE TABLE draft (
 draft_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 owner_id BIGINT UNSIGNED NOT NULL,
 title VARCHAR(160) NULL,
 body TEXT NOT NULL,
 draft_status ENUM('private','published','deleted') NOT NULL DEFAULT 'private',
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
 CONSTRAINT fk_draft_owner FOREIGN KEY(owner_id) REFERENCES account(account_id) ON DELETE RESTRICT,
 INDEX ix_draft_owner_status_updated(owner_id,draft_status,updated_at)
) ENGINE=InnoDB;
CREATE TABLE publication (
 publication_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 draft_id BIGINT UNSIGNED NOT NULL UNIQUE,
 publication_status ENUM('pending','approved','hidden','removed') NOT NULL DEFAULT 'pending',
 published_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 reviewed_at TIMESTAMP NULL,
 CONSTRAINT fk_publication_draft FOREIGN KEY(draft_id) REFERENCES draft(draft_id) ON DELETE RESTRICT,
 INDEX ix_publication_status_time(publication_status,published_at)
) ENGINE=InnoDB;
CREATE TABLE tag (
 tag_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 label VARCHAR(40) NOT NULL UNIQUE
) ENGINE=InnoDB;
CREATE TABLE draft_tag (
 draft_id BIGINT UNSIGNED NOT NULL,
 tag_id BIGINT UNSIGNED NOT NULL,
 PRIMARY KEY(draft_id,tag_id),
 CONSTRAINT fk_dt_draft FOREIGN KEY(draft_id) REFERENCES draft(draft_id) ON DELETE CASCADE,
 CONSTRAINT fk_dt_tag FOREIGN KEY(tag_id) REFERENCES tag(tag_id) ON DELETE RESTRICT
) ENGINE=InnoDB;
CREATE TABLE content_report (
 report_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 publication_id BIGINT UNSIGNED NOT NULL,
 reporter_id BIGINT UNSIGNED NOT NULL,
 category ENUM('harassment','spam','threat','privacy','other') NOT NULL,
 details VARCHAR(1000) NULL,
 report_status ENUM('open','resolved','dismissed') NOT NULL DEFAULT 'open',
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CONSTRAINT fk_report_pub FOREIGN KEY(publication_id) REFERENCES publication(publication_id) ON DELETE RESTRICT,
 CONSTRAINT fk_reporter FOREIGN KEY(reporter_id) REFERENCES account(account_id) ON DELETE RESTRICT,
 INDEX ix_report_status_time(report_status,created_at), INDEX ix_report_pub(publication_id)
) ENGINE=InnoDB;
CREATE TABLE moderation_action (
 action_id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
 publication_id BIGINT UNSIGNED NOT NULL,
 moderator_id BIGINT UNSIGNED NOT NULL,
 decision ENUM('approve','hide','remove','restore') NOT NULL,
 rationale VARCHAR(1000) NOT NULL,
 created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 CONSTRAINT fk_action_pub FOREIGN KEY(publication_id) REFERENCES publication(publication_id) ON DELETE RESTRICT,
 CONSTRAINT fk_action_mod FOREIGN KEY(moderator_id) REFERENCES account(account_id) ON DELETE RESTRICT,
 INDEX ix_action_pub_time(publication_id,created_at)
) ENGINE=InnoDB;

DELIMITER $$
CREATE TRIGGER trg_draft_guard_update BEFORE UPDATE ON draft FOR EACH ROW
BEGIN
 IF OLD.draft_status='deleted' AND NEW.draft_status<>'deleted' THEN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Deleted drafts cannot be reactivated';
 END IF;
 SET NEW.updated_at=CURRENT_TIMESTAMP;
END$$
CREATE TRIGGER trg_publication_guard_insert BEFORE INSERT ON publication FOR EACH ROW
BEGIN
 DECLARE v_status VARCHAR(20);
 SELECT draft_status INTO v_status FROM draft WHERE draft_id=NEW.draft_id;
 IF v_status IS NULL OR v_status<>'private' THEN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Only a private draft can be published';
 END IF;
END$$
CREATE PROCEDURE sp_create_draft(IN p_owner BIGINT UNSIGNED, IN p_title VARCHAR(160), IN p_body TEXT)
BEGIN
 IF CHAR_LENGTH(TRIM(p_body))=0 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft body cannot be empty'; END IF;
 INSERT INTO draft(owner_id,title,body) VALUES(p_owner,p_title,p_body);
 SELECT LAST_INSERT_ID() AS draft_id;
END$$
CREATE PROCEDURE sp_publish_draft(IN p_owner BIGINT UNSIGNED, IN p_draft BIGINT UNSIGNED)
BEGIN
 DECLARE v_owner BIGINT UNSIGNED; DECLARE v_status VARCHAR(20);
 DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
 START TRANSACTION;
 SELECT owner_id,draft_status INTO v_owner,v_status FROM draft WHERE draft_id=p_draft FOR UPDATE;
 IF v_owner IS NULL OR v_owner<>p_owner OR v_status<>'private' THEN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft missing, not owned, or not private';
 END IF;
 INSERT INTO publication(draft_id) VALUES(p_draft);
 UPDATE draft SET draft_status='published' WHERE draft_id=p_draft;
 COMMIT;
 SELECT LAST_INSERT_ID() AS publication_id;
END$$
CREATE PROCEDURE sp_moderate(IN p_publication BIGINT UNSIGNED, IN p_moderator BIGINT UNSIGNED,
 IN p_decision VARCHAR(10), IN p_rationale VARCHAR(1000))
BEGIN
 DECLARE v_status VARCHAR(20);
 DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
 IF p_decision NOT IN ('approve','hide','remove','restore') THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid decision'; END IF;
 START TRANSACTION;
 SELECT publication_status INTO v_status FROM publication WHERE publication_id=p_publication FOR UPDATE;
 IF v_status IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Publication not found'; END IF;
 INSERT INTO moderation_action(publication_id,moderator_id,decision,rationale) VALUES(p_publication,p_moderator,p_decision,p_rationale);
 UPDATE publication SET publication_status=CASE p_decision WHEN 'approve' THEN 'approved' WHEN 'hide' THEN 'hidden' WHEN 'remove' THEN 'removed' WHEN 'restore' THEN 'approved' END, reviewed_at=CURRENT_TIMESTAMP WHERE publication_id=p_publication;
 UPDATE content_report SET report_status='resolved' WHERE publication_id=p_publication AND report_status='open';
 COMMIT;
END$$
DELIMITER ;

CREATE VIEW v_public_feed AS
 SELECT p.publication_id,p.published_at,d.title,d.body
 FROM publication p JOIN draft d ON d.draft_id=p.draft_id
 WHERE p.publication_status='approved' AND d.draft_status='published';
CREATE VIEW v_moderation_queue AS
 SELECT p.publication_id,p.published_at,COUNT(r.report_id) AS open_reports
 FROM publication p JOIN content_report r ON r.publication_id=p.publication_id
 WHERE r.report_status='open' GROUP BY p.publication_id,p.published_at;

INSERT INTO account(email,display_name,account_role) VALUES
 ('alex@example.test','Alex','user'),('sam@example.test','Sam','user'),('mod@example.test','Moderator','moderator'),('lee@example.test','Lee','user');
INSERT INTO draft(owner_id,title,body,draft_status) VALUES
 (1,'A note to tomorrow','I hope tomorrow feels a little lighter.','private'),
 (1,'Unsent apology','I should have listened more carefully.','private'),
 (2,'Small courage','Starting again is still progress.','private'),
 (4,'Quiet thought','A fictional sample for database testing.','private'),
 (2,'Removed sample','Example text retained for a moderation demonstration.','private');
INSERT INTO publication(draft_id,publication_status) VALUES(1,'approved'),(3,'approved'),(5,'hidden');
UPDATE draft SET draft_status='published' WHERE draft_id IN (1,3,5);
INSERT INTO tag(label) VALUES('hope'),('reflection'),('courage');
INSERT INTO draft_tag VALUES(1,1),(1,2),(3,3),(4,2);
INSERT INTO content_report(publication_id,reporter_id,category,details) VALUES
 (1,2,'other','Synthetic sample report'),(3,1,'spam','Synthetic sample report');
INSERT INTO moderation_action(publication_id,moderator_id,decision,rationale) VALUES
 (1,3,'approve','Synthetic seed approval'),(3,3,'approve','Synthetic seed approval'),(3,3,'hide','Synthetic seed action');

-- Demonstration queries
SELECT draft_id,title,draft_status,updated_at FROM draft WHERE owner_id=1 ORDER BY updated_at DESC;
SELECT * FROM v_public_feed ORDER BY published_at DESC;
SELECT t.label,COUNT(*) AS drafts_with_tag FROM tag t JOIN draft_tag dt USING(tag_id) GROUP BY t.tag_id,t.label ORDER BY drafts_with_tag DESC;
SELECT * FROM v_moderation_queue ORDER BY open_reports DESC;
-- Candidate indexes for manual performance testing with EXPLAIN ANALYZE on representative synthetic data:
-- EXPLAIN ANALYZE SELECT draft_id,title FROM draft WHERE owner_id=1 AND draft_status='private' ORDER BY updated_at DESC LIMIT 20;
-- EXPLAIN ANALYZE SELECT publication_id,published_at FROM publication WHERE publication_status='approved' ORDER BY published_at DESC LIMIT 50;
