--جدول مشتریان
CREATE TABLE Customer (
    customer_id INT PRIMARY KEY,
    full_name VARCHAR(100) NOT NULL,
    phone VARCHAR(11) NOT NULL CHECK (phone SIMILAR TO '09[0-9]{9}'), -- شروع با ۰۹ و ۱۱ رقم
    email VARCHAR(100) UNIQUE -- یکتا بودن ایمیل غیر تهی
);

--جدول خودروها
CREATE TABLE Vehicle (
    vin VARCHAR(17) PRIMARY KEY,
    plate_no VARCHAR(20) NOT NULL UNIQUE CHECK (plate_no SIMILAR TO 'IR [0-9]{2}[A-Z][0-9]{3}'), -- فرمت IR 11A111 و یکتا 
    brand VARCHAR(50) NOT NULL,
    model VARCHAR(50) NOT NULL,
    model_year INT NOT NULL CHECK (model_year BETWEEN 1980 AND 2035), -- سال ساخت معتبر
    customer_id INT NOT NULL,
    FOREIGN KEY (customer_id) REFERENCES Customer(customer_id) ON DELETE RESTRICT -- عدم حذف مشتری دارای خودرو
);

--جدول قطعات انبار
CREATE TABLE Part (
    part_id INT PRIMARY KEY,
    name VARCHAR(100) NOT NULL UNIQUE, -- نام یکتای قطعات
    unit_price NUMERIC(10, 2) NOT NULL CHECK (unit_price > 0), -- قیمت مثبت
    stock_qty INT NOT NULL CHECK (stock_qty >= 0)
);

--جدول سفارشات تعمیر
CREATE TABLE Repair_Order (
    order_id INT PRIMARY KEY,
    opened_at TIMESTAMP NOT NULL,
    status VARCHAR(10) NOT NULL CHECK (status IN ('OPEN', 'CLOSED')), -- فقط باز یا بسته
    closed_at TIMESTAMP,
    labor_cost NUMERIC(10, 2) NOT NULL CHECK (labor_cost > 0), -- اجرت مثبت
    part_id INT,
    part_qty INT CHECK (part_qty > 0), -- تعداد قطعه مثبت
    vin VARCHAR(17) NOT NULL,
    FOREIGN KEY (part_id) REFERENCES Part(part_id) ON DELETE RESTRICT, -- محدودیت حذف ارجاعی
    FOREIGN KEY (vin) REFERENCES Vehicle(vin) ON DELETE RESTRICT,
    CONSTRAINT chk_order_dates CHECK (
        (status = 'OPEN' AND closed_at IS NULL) OR 
        (status = 'CLOSED' AND closed_at IS NOT NULL) -- همخوانی وضعیت و تاریخ بسته شدن
    )
);

--جدول فاکتورها
CREATE TABLE Invoice (
    invoice_id INT PRIMARY KEY,
    order_id INT NOT NULL UNIQUE, -- رابطه یک به یک سمت فاکتور
    issued_at TIMESTAMP NOT NULL,
    total_amount NUMERIC(10, 2) NOT NULL CHECK (total_amount > 0),
    status VARCHAR(10) NOT NULL CHECK (status IN ('UNPAID', 'PARTIAL', 'PAID')), -- وضعیت فاکتور مجاز
    FOREIGN KEY (order_id) REFERENCES Repair_Order(order_id) ON DELETE RESTRICT
);

--دول پرداخت‌ها
CREATE TABLE Payment (
    payment_id INT PRIMARY KEY,
    invoice_id INT NOT NULL,
    paid_at TIMESTAMP NOT NULL,
    amount NUMERIC(10, 2) NOT NULL CHECK (amount > 0), -- مبلغ مثبت
    method VARCHAR(10) NOT NULL CHECK (method IN ('CARD', 'CASH', 'TRANSFER')), -- روش مجاز
    FOREIGN KEY (invoice_id) REFERENCES Invoice(invoice_id) ON DELETE CASCADE -- پاکسازی آبشاری
);

-- ========================================================================
-- ۲. پیاده‌سازی تریگرها و ویوهای امتیازی (بخش پیشرفته)
-- ========================================================================

-- تریگر امتیازی ۱: مدیریت موجودی انبار هنگام ثبت یا حذف سفارش
CREATE OR REPLACE FUNCTION fn_manage_part_stock()
RETURNS TRIGGER AS $$
BEGIN
    IF (TG_OP = 'INSERT') THEN
        IF NEW.part_id IS NOT NULL AND NEW.part_qty IS NOT NULL THEN
            IF (SELECT stock_qty FROM Part WHERE part_id = NEW.part_id) < NEW.part_qty THEN
                RAISE EXCEPTION 'خطا: موجودی قطعه در انبار کافی نیست!'; -- کنترل کمبود قطعه
            END IF;
            UPDATE Part SET stock_qty = stock_qty - NEW.part_qty WHERE part_id = NEW.part_id;
        END IF;
        RETURN NEW;
    ELSIF (TG_OP = 'DELETE') THEN
        IF OLD.part_id IS NOT NULL AND OLD.part_qty IS NOT NULL THEN
            UPDATE Part SET stock_qty = stock_qty + OLD.part_qty WHERE part_id = OLD.part_id; -- بازگردانی قطعه
        END IF;
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_manage_stock
AFTER INSERT OR DELETE ON Repair_Order
FOR EACH ROW EXECUTE FUNCTION fn_manage_part_stock();


-- تریگر امتیازی ۲: محاسبه خودکار و مسدودسازی تغییر دستی مبلغ فاکتور
CREATE OR REPLACE FUNCTION fn_calculate_invoice_amount()
RETURNS TRIGGER AS $$
DECLARE
    v_labor_cost NUMERIC(10, 2);
    v_part_qty INT;
    v_unit_price NUMERIC(10, 2);
BEGIN
    IF (TG_OP = 'INSERT') THEN
        SELECT ro.labor_cost, ro.part_qty, COALESCE(p.unit_price, 0)
        INTO v_labor_cost, v_part_qty, v_unit_price
        FROM Repair_Order ro
        LEFT JOIN Part p ON ro.part_id = p.part_id
        WHERE ro.order_id = NEW.order_id;

        -- فرمول محاسبه کل فاکتور
        NEW.total_amount := v_labor_cost + (COALESCE(v_part_qty, 0) * v_unit_price);
        RETURN NEW;
    ELSIF (TG_OP = 'UPDATE') THEN
        IF NEW.total_amount IS DISTINCT FROM OLD.total_amount THEN
            RAISE EXCEPTION 'خطا: ویرایش دستی مبلغ کل فاکتور مجاز نیست!'; -- مسدودسازی آپدیت دستی
        END IF;
        RETURN NEW;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_calculate_invoice
BEFORE INSERT OR UPDATE ON Invoice
FOR EACH ROW EXECUTE FUNCTION fn_calculate_invoice_amount();


-- تریگر امتیازی ۳: مدیریت قوانین پرداخت و تغییر خودکار وضعیت فاکتور
CREATE OR REPLACE FUNCTION fn_process_payment()
RETURNS TRIGGER AS $$
DECLARE
    v_invoice_total NUMERIC(10, 2);
    v_invoice_status VARCHAR(10);
    v_total_paid NUMERIC(10, 2);
BEGIN
    SELECT total_amount, status INTO v_invoice_total, v_invoice_status
    FROM Invoice WHERE invoice_id = NEW.invoice_id;

    IF v_invoice_status = 'PAID' THEN
        RAISE EXCEPTION 'خطا: این فاکتور قبلاً تسویه شده است!'; -- ممنوعیت فاکتور تسویه شده
    END IF;

    SELECT COALESCE(SUM(amount), 0) + NEW.amount INTO v_total_paid
    FROM Payment WHERE invoice_id = NEW.invoice_id;

    IF v_total_paid > v_invoice_total THEN
        RAISE EXCEPTION 'خطا: مبلغ پرداختی فراتر از کل مبلغ فاکتور است!';
    END IF;

    -- به‌روزرسانی خودکار وضعیت فاکتور
    IF v_total_paid = v_invoice_total THEN
        UPDATE Invoice SET status = 'PAID' WHERE invoice_id = NEW.invoice_id;
    ELSE
        UPDATE Invoice SET status = 'PARTIAL' WHERE invoice_id = NEW.invoice_id;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_process_payment
BEFORE INSERT ON Payment
FOR EACH ROW EXECUTE FUNCTION fn_process_payment();


-- ویوهای کاربردی
CREATE VIEW Invoice_Summary AS
SELECT i.invoice_id, c.full_name AS customer_name, v.plate_no, i.total_amount, i.status AS settlement_status
FROM Invoice i
JOIN Repair_Order ro ON i.order_id = ro.order_id
JOIN Vehicle v ON ro.vin = v.vin
JOIN Customer c ON v.customer_id = c.customer_id;

CREATE VIEW Critical_Parts AS
SELECT part_id, name, stock_qty, unit_price FROM Part WHERE stock_qty < 3;


-- ========================================================================
-- ۳. درج دقیق داده‌های اولیه (Seed Data) مطابق پیوست
-- ========================================================================

INSERT INTO Customer VALUES 
(1, 'Ali Ahmadi', '09121111111', 'ali@example.com'),
(2, 'Sara Mohammadi', '09122222222', 'sara@example.com'),
(3, 'Reza Karimi', '09123333333', 'reza@example.com'),
(4, 'Hassan Nouri', '09124444444', 'hassan@example.com'),
(5, 'Zahra Jafari', '09125555555', 'zahra@example.com'),
(6, 'Nima Ahmadi', '09126666666', 'nima@example.com'),
(7, 'Fatemeh Rahimi', '09127777777', 'fatemeh@example.com'),
(8, 'Soheil Rahimi', '09128888888', 'soheil@example.com'),
(9, 'Neda Shirazi', '09129999999', 'neda@example.com'),
(10, 'Sina Kamali', '09351111111', 'sina@example.com'); --

INSERT INTO Vehicle VALUES 
('VIN001', 'IR 11A111', 'Honda', 'Accord', 2012, 1),
('VIN002', 'IR 22B222', 'Chrysler', '300', 2016, 2),
('VIN003', 'IR 33C333', 'Toyota', 'Camry', 2020, 3),
('VIN004', 'IR 44D444', 'Ford', 'Mustang', 2019, 4),
('VIN005', 'IR 55E555', 'Hyundai', 'Sonata', 2017, 5),
('VIN006', 'IR 66F666', 'BMW', '320i', 2021, 6),
('VIN007', 'IR 77G777', 'Kia', 'Optima', 2015, 7),
('VIN008', 'IR 88H888', 'Nissan', 'Altima', 2019, 8),
('VIN009', 'IR 99I999', 'Honda', 'Civic', 2018, 9),
('VIN010', 'IR 10J100', 'Benz', 'C200', 2018, 10); --

INSERT INTO Part VALUES 
(1, 'Brake Pad Set', 80.00, 5),
(2, 'Oil Filter', 12.00, 10),
(3, 'AC Gas Can', 25.00, 3),
(4, 'Spark Plug', 15.00, 20),
(5, 'Car Battery', 120.00, 4),
(6, 'Air Filter', 18.00, 15),
(7, 'Cabin Filter', 22.00, 8),
(8, 'Wiper Blade', 10.00, 25),
(9, 'Timing Belt', 90.00, 2),
(10, 'Fuel Pump', 150.00, 5); --

INSERT INTO Repair_Order VALUES 
(1, '2024-01-01', 'CLOSED', '2024-01-02', 50.00, 2, 1, 'VIN001'),
(2, '2024-01-03', 'OPEN', NULL, 40.00, 1, 1, 'VIN002'),
(3, '2024-01-05', 'CLOSED', '2024-01-06', 80.00, 4, 4, 'VIN003'),
(4, '2024-01-10', 'CLOSED', '2024-01-11', 30.00, 5, 1, 'VIN004'),
(5, '2024-01-12', 'OPEN', NULL, 25.00, 6, 1, 'VIN005'),
(6, '2024-01-15', 'CLOSED', '2024-01-16', 60.00, 2, 1, 'VIN006'),
(7, '2024-01-16', 'CLOSED', '2024-01-16', 15.00, 8, 2, 'VIN006'),
(8, '2024-01-18', 'CLOSED', '2024-01-19', 20.00, 7, 1, 'VIN006'),
(9, '2024-01-20', 'CLOSED', '2024-01-21', 45.00, 3, 1, 'VIN007'),
(10, '2024-01-22', 'CLOSED', '2024-01-23', 55.00, 2, 1, 'VIN008'); --

INSERT INTO Invoice VALUES 
(1, 1, '2024-01-02', 62.00, 'PAID'),
(2, 3, '2024-01-06', 140.00, 'PARTIAL'), -- اتصال دقیق به سفارش ۳ طبق سناریو 
(3, 4, '2024-01-11', 150.00, 'UNPAID'),
(4, 6, '2024-01-16', 72.00, 'PAID'),
(5, 7, '2024-01-16', 35.00, 'PAID'),
(6, 8, '2024-01-19', 42.00, 'PAID'),
(7, 9, '2024-01-21', 70.00, 'PAID'),
(8, 10, '2024-01-23', 67.00, 'PARTIAL'); -- 

INSERT INTO Payment VALUES 
(1, 1, '2024-01-02', 62.00, 'CARD'),
(2, 2, '2024-01-07', 100.00, 'CASH'),
(3, 4, '2024-01-16', 72.00, 'TRANSFER'),
(4, 5, '2024-01-17', 35.00, 'CARD'),
(5, 6, '2024-01-19', 42.00, 'CASH'),
(6, 7, '2024-01-22', 70.00, 'CARD'),
(7, 8, '2024-01-24', 40.00, 'TRANSFER'); --