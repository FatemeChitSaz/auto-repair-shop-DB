
--۱. تاریخچه تعمیرات یک مشتری خاص (Ali Ahmadi)
SELECT c.full_name, v.plate_no, ro.opened_at, ro.labor_cost
FROM public.repair_order ro
JOIN public.vehicle v ON ro.vin = v.vin
JOIN public.customer c ON v.customer_id = c.customer_id
WHERE c.full_name = 'Ali Ahmadi';

--۲. مجموع درآمد قطعی تعمیرگاه از فاکتورهای پرداخت شده
SELECT SUM(amount) AS total_confirmed_revenue
FROM Payment;

--۳. قطعات پر مصرف (خروجی انتظار: Oil Filter)
SELECT p.name, SUM(ro.part_qty) AS total_consumed
FROM Repair_Order ro
JOIN Part p ON ro.part_id = p.part_id
GROUP BY p.name
ORDER BY total_consumed DESC
LIMIT 1;

--۴. لیست بدهکاران و مجموع مبلغ باقی‌مانده بدهی هر کدام
SELECT c.full_name, c.phone, 
       SUM(i.total_amount - COALESCE((SELECT SUM(p.amount) FROM Payment p WHERE p.invoice_id = i.invoice_id), 0)) AS remaining_debt
FROM Invoice i
JOIN Repair_Order ro ON i.order_id = ro.order_id
JOIN Vehicle v ON ro.vin = v.vin
JOIN Customer c ON v.customer_id = c.customer_id
WHERE i.status IN ('UNPAID', 'PARTIAL')
GROUP BY c.full_name, c.phone;

--۵. خودروهای بدون خرابی (خروجی انتظار: Honda Civic و Benz C200)
SELECT brand, model, plate_no 
FROM Vehicle 
WHERE vin NOT IN (SELECT DISTINCT vin FROM Repair_Order);

--۶. گزارش هزینه کل خودروی BMW 320i (مجموع قطعه + اجرت)
SELECT v.brand, v.model, 
       SUM(ro.labor_cost + (ro.part_qty * p.unit_price)) AS total_vehicle_cost
FROM Repair_Order ro
JOIN Vehicle v ON ro.vin = v.vin
JOIN Part p ON ro.part_id = p.part_id
WHERE v.brand = 'BMW' AND v.model = '320i'
GROUP BY v.brand, v.model;

--۷. مشتریان وفادار VIP (بیش از ۲ بار سفارش - خروجی انتظار: Nima Ahmadi)
SELECT c.full_name, c.phone, COUNT(ro.order_id) AS total_orders
FROM Repair_Order ro
JOIN Vehicle v ON ro.vin = v.vin
JOIN Customer c ON v.customer_id = c.customer_id
GROUP BY c.full_name, c.phone
HAVING COUNT(ro.order_id) > 2;

--۸. میانگین اجرتهای تعمیر در سفارشات بسته شده (CLOSED)
SELECT ROUND(AVG(labor_cost), 2) AS group_avg_labor_cost 
FROM Repair_Order 
WHERE status = 'CLOSED';

--۹. موجودی‌های راکد (قطعاتی که اصلاً در هیچ سفارشی مصرف نشده‌اند)
SELECT name, stock_qty FROM Part 
WHERE part_id NOT IN (SELECT DISTINCT part_id FROM Repair_Order WHERE part_id IS NOT NULL);

-- ========================================================================
--۱۰. تست محدودیت‌ها (FAIL EXPECTED - خطای دیتابیس نشانه صحت طراحی است)
-- ========================================================================
--۱. تستِ شماره تلفن (باید خطا بدهد چون با ۰۹ شروع نشده)
INSERT INTO Customer VALUES (11, 'Wrong Phone', '07123456789', 'wrong@example.com'); -- EXPECTED FAIL

--۲. تستِ مبلغِ منفی (باید خطا بدهد)
INSERT INTO Payment VALUES (8, 1, '2024-01-25', -100.0, 'CASH'); -- EXPECTED FAIL

--۳. تستِ وضعیتِ نامعتبر (باید خطا بدهد چون STATUS فقط OPEN یا CLOSED است)
INSERT INTO Repair_Order (order_id, opened_at, status, labor_cost, vin) 
VALUES (11, '2024-01-25', 'PENDING', 50.0, 'VIN001'); -- EXPECTED FAIL

-- ========================================================================
--۱۱. سناریوهای تست بخش‌های امتیازی (صحت عملکرد تریگرها و ویوها)
-- ========================================================================
SELECT * FROM Invoice_Summary;
SELECT * FROM Critical_Parts;