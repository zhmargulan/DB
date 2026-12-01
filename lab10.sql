CREATE TABLE accounts
(
    id      SERIAL PRIMARY KEY,
    name    VARCHAR(100) NOT NULL,
    balance DECIMAL(10, 2) DEFAULT 0.00
);
CREATE TABLE products
(
    id      SERIAL PRIMARY KEY,
    shop    VARCHAR(100)   NOT NULL,
    product VARCHAR(100)   NOT NULL,
    price   DECIMAL(10, 2) NOT NULL
);
-- Insert test data
INSERT INTO accounts (name, balance)
VALUES ('Alice', 1000.00),
       ('Bob', 500.00),
       ('Wally', 750.00);
INSERT INTO products (shop, product, price)
VALUES ('Joe''s Shop', 'Coke', 2.50),
       ('Joe''s Shop', 'Pepsi', 3.00);

-- 3.2
BEGIN;
UPDATE accounts
SET balance = balance - 100.00
WHERE name = 'Alice'; -- 900
UPDATE accounts
SET balance = balance + 100.00
WHERE name = 'Bob'; -- 600
COMMIT;
-- it is important because we want the transaction to be atomic and do both of the updates at once
--  if the system crashed then Alice could lose her balance and Bob may have not received his 100

-- 3.3
BEGIN;
UPDATE accounts
SET balance = balance - 500.00
WHERE name = 'Alice';
SELECT *
FROM accounts
WHERE name = 'Alice';
-- now 400 only
-- Oops! Wrong amount, let's undo
ROLLBACK; -- returns to 900
SELECT *
FROM accounts
WHERE name = 'Alice';
COMMIT;
-- we would use rollback if for example the balance of Alice would be negative after taking 500 from it so we roll it back and say that there is not enough money on balamce

-- 3.4
BEGIN;
UPDATE accounts
SET balance = balance - 100.00
WHERE name = 'Alice';
SAVEPOINT my_savepoint;
UPDATE accounts
SET balance = balance + 100.00
WHERE name = 'Bob';
-- Oops, should transfer to Wally instead
ROLLBACK TO my_savepoint;
UPDATE accounts
SET balance = balance + 100.00
WHERE name = 'Wally';
COMMIT;
-- 800, 600, 850
-- bob's balance was never changed because it was rolleb back
-- in long transactions it is better to return to a savepoint and try other query if possible instead of restarting the whole transaction from scratch

-- 3.5
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT *
FROM products
WHERE shop = 'Joe''s Shop';
-- 2,5 and 3
-- Wait for Terminal 2 to make changes and COMMIT
-- Then re-run:
SELECT *
FROM products
WHERE shop = 'Joe''s Shop'; -- now only 3,5
COMMIT;

BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE;
SELECT *
FROM products
WHERE shop = 'Joe''s Shop';

SELECT *
FROM products
WHERE shop = 'Joe''s Shop';
COMMIT;
-- READ COMMITTED might do phantom reads while serialazable won't

-- 3.6
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT MAX(price), MIN(price)
FROM products
WHERE shop = 'Joe''s Shop';
-- Wait for Terminal 2
SELECT MAX(price), MIN(price)
FROM products
WHERE shop = 'Joe''s Shop'; -- it does not see the inserted row, the phantom read did not occur because of psotgresql standards differing
COMMIT;
-- A transaction re-executes a query returning a set of rows and finds that the set of rows has changed (e.g., new rows have been inserted, or rows have been deleted) due to another recently committed transaction. The set of results is different.
-- serializable and in postgres repeatable read too

-- 3.7
BEGIN TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT *
FROM products
WHERE shop = 'Joe''s Shop';
-- Wait for Terminal 2 to UPDATE but NOT commit
SELECT *
FROM products
WHERE shop = 'Joe''s Shop';
-- No, Terminal 1 did not see the price of 99.99. In PostgreSQL, dirty reads are impossible
-- dirty read is A transaction reads data written by another concurrent transaction that has not yet been committed. If that other transaction rolls back, the first transaction has read data that never officially existed.
-- Wait for Terminal 2 to ROLLBACK
SELECT *
FROM products
WHERE shop = 'Joe''s Shop';
COMMIT;
-- read uncommitted is dangerous because other transcations like that may read data that other transcation has not yet finished modiying

-- 4.1
DO
$$
BEGIN
UPDATE accounts SET balance = balance - 200.00 WHERE name = 'Bob' AND balance >= 200.00;
IF NOT FOUND THEN
            RAISE EXCEPTION 'Insufficient funds';
END IF;
UPDATE accounts SET balance = balance + 200.00 WHERE name = 'Wally';
RAISE NOTICE 'Transactions succesful.';
EXCEPTION
     WHEN OTHERS THEN
        RAISE EXCEPTION 'Transaction failed: %', SQLERRM;
END;
$$;

-- 4.2
BEGIN;
-- 1. Insert a new product
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Sprite', 4.00);
-- 2. Create a savepoint
SAVEPOINT first_sp;
-- 3. Update the price
UPDATE products SET price = 5.00 WHERE product = 'Sprite';
-- 4. Create another savepoint
SAVEPOINT second_sp;
-- 5. Delete the product
DELETE FROM products WHERE product = 'Sprite';
-- 6. Roll back to the first savepoint
ROLLBACK TO first_sp;
-- 7. Commit
COMMIT;
-- The 'Sprite' product exists in the table with a price of 4.00.
-- The update to 5.00 and the delete were completely rolled back.
SELECT * FROM products WHERE product = 'Sprite';

-- 4.3
-- Scenario A: READ COMMITTED (Race Condition occurs)
-- Terminal 1:
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT balance FROM accounts WHERE name = 'Alice'; -- sees 1000.00
-- Wait for Terminal 2 to SELECT...

-- Terminal 2:
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT balance FROM accounts WHERE name = 'Alice'; -- sees 1000.00

-- Terminal 1 continues:
UPDATE accounts SET balance = balance - 600 WHERE name = 'Alice'; -- deducts 600
COMMIT; -- balance is now 400.00

-- Terminal 2 continues:
-- It already saw 1000, but when it runs the UPDATE, PostgreSQL applies it to the *current* row.
UPDATE accounts SET balance = balance - 600 WHERE name = 'Alice';
COMMIT;
-- Result: Alice's balance is -200.00. Both withdrawals succeeded, creating a race condition.

-- Scenario B: REPEATABLE READ (Transaction isolation prevents the race condition)
-- Terminal 1:
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT balance FROM accounts WHERE name = 'Alice'; -- sees 1000.00

-- Terminal 2:
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT balance FROM accounts WHERE name = 'Alice'; -- sees 1000.00

-- Terminal 1 continues:
UPDATE accounts SET balance = balance - 600 WHERE name = 'Alice';
COMMIT; -- balance is now 400.00

-- Terminal 2 continues:
UPDATE accounts SET balance = balance - 600 WHERE name = 'Alice';
-- ERROR: could not serialize access due to concurrent update.
-- PostgreSQL detects that Terminal 1 modified this row after Terminal 2's snapshot was taken.
-- Terminal 2 must ROLLBACK and retry the transaction.
-- Result: The database is protected. Alice's balance is 400.00.

-- 4.4
-- Scenario A: The Problem (No transactions used properly)
-- 1. Sally runs:
SELECT MIN(price) FROM products WHERE shop = 'Joe''s Shop'; -- sees 2.50

-- 2. While Sally is looking at her screen, Joe runs:
BEGIN;
DELETE FROM products WHERE shop = 'Joe''s Shop';
INSERT INTO products (shop, product, price) VALUES ('Joe''s Shop', 'Fanta', 1.00);
COMMIT;

-- 3. Sally then runs her second query:
SELECT MAX(price) FROM products WHERE shop = 'Joe''s Shop'; -- sees 1.00

-- Result: Sally's application records MIN = 2.50 and MAX = 1.00.
-- This means MAX < MIN, which is logically impossible and breaks her reports.

-- Scenario B: The Fix (Using Transactions)
-- If Sally wraps her reads in a transaction with REPEATABLE READ (or SERIALIZABLE):
-- Terminal 1 (Sally):
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ;
SELECT MIN(price) FROM products WHERE shop = 'Joe''s Shop'; -- sees 2.50

-- Terminal 2 (Joe) does his DELETE and INSERT and COMMITs.

-- Terminal 1 (Sally) runs her second query:
SELECT MAX(price) FROM products WHERE shop = 'Joe''s Shop'; -- still sees 3.00!
COMMIT;

-- Result: Sally sees MIN = 2.50 and MAX = 3.00.
-- The transaction guarantees she sees a consistent snapshot of the database. MAX < MIN never happens.

-- -- 5
-- 1. Atomicity ensures a money transfer either completes entirely or fails completely, Consistency ensures the total money in the bank remains the same, Isolation prevents concurrent transfers from interfering with each other, and Durability guarantees the transfer survives a power outage once committed.
-- 2. COMMIT permanently saves all changes made during the current transaction to the database, whereas ROLLBACK discards all those changes and reverts the database to its state before the transaction began.
-- 3. You use a SAVEPOINT to undo a specific mistake in a long transaction without having to discard all the successful preceding work and restart the entire process from scratch.
-- 4. The levels increase in strictness from READ UNCOMMITTED (allows dirty, non-repeatable, and phantom reads) to READ COMMITTED (prevents dirty reads), REPEATABLE READ (prevents non-repeatable reads), and SERIALIZABLE (prevents all anomalies).
-- 5. A dirty read occurs when a transaction reads uncommitted data from another transaction, a phenomenon allowed only by the READ UNCOMMITTED isolation level in standard SQL, though PostgreSQL blocks it entirely.
-- 6. A non-repeatable read happens when a transaction re-reads a row and finds it changed by another committed transaction, such as checking your bank balance and seeing a different amount two seconds later because a pending charge went through.
-- 7. A phantom read occurs when a re-executed query returns new rows inserted by another transaction, a phenomenon prevented by the SERIALIZABLE level in standard SQL and by both REPEATABLE READ and SERIALIZABLE in PostgreSQL.
-- 8. You choose READ COMMITTED because it avoids the aggressive locking and frequent transaction aborts required to enforce strict serializability, allowing for much higher throughput and system performance.
-- 9. Transactions group operations into atomic units and use isolation levels to prevent concurrent processes from interfering with each other, ensuring the database always transitions from one valid state to another.
-- 10. If the database crashes, any uncommitted changes are automatically discarded during the recovery process to ensure the database remains in a consistent state, preserving only successfully committed data.