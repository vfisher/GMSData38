SET QUOTED_IDENTIFIER, ANSI_NULLS ON
GO
CREATE PROCEDURE [dbo].[t_SaleCanRet]
  @ParamsIn nvarchar(max),
  @ParamsOut nvarchar(max) OUTPUT
/* Управляет поведением Торгового клиента при возвратном чеке */
AS
BEGIN
  SET NOCOUNT ON

  DECLARE
    @DocID bigint,
    @OurID int,
    @WPID int,
    @CRID int,
    @IsFreeRet bit,
    @SaleDocID bigint, /* Номер соответствующего документа продажи */ 
    @CheckRet bit,     /* Проверять наличие товаров для возврата */
    @DocDate smalldatetime, /* Проверять наличие товаров для возврата */
    @Continue bit,        /* Продолжать создание возвратного чека | Чек найден */ 
    @Msg nvarchar(200),   /* Сообщение, выдаваемое пользователю */
    @AChID bigint,
    @PayFormName varchar(200),
    @CashType int,
    @InetChequeNum varchar(200),
    @SetChangeInetChequeNumForCRRet bit,
    @CallToExternalDBCompleted bit

  SELECT
    @DocID = TRY_CONVERT(bigint, JSON_VALUE(@ParamsIn, '$.DocID')),
    @OurID = CONVERT(int, JSON_VALUE(@ParamsIn, '$.OurID')),
    @WPID = CONVERT(int, JSON_VALUE(@ParamsIn, '$.WPID')),
    @CRID = CONVERT(int, JSON_VALUE(@ParamsIn, '$.CRID')),
    @CallToExternalDBCompleted = ISNULL(JSON_VALUE(@ParamsIn, '$.CallToExternalDBCompleted'), 1),
    @IsFreeRet = CASE
      WHEN JSON_VALUE(@ParamsIn, '$.IsFreeRet') IN ('true', '1')
        THEN 1
      ELSE 0
    END

  SELECT
    @Continue = 1,
    @CheckRet = 1,
    @Msg = N''

  IF @IsFreeRet = 1
    BEGIN
      SELECT
        @SaleDocID = @DocID,
        @CheckRet = 0,
        @DocDate = GETDATE()
    END
  ELSE
    BEGIN
      SELECT
        @AChID = ChID,
        @SaleDocID = DocID,
        @DocDate = DocDate
      FROM t_Sale
      WHERE DocID = @DocID AND OurID = @OurID

      IF @SaleDocID IS NULL AND @CallToExternalDBCompleted = 1
        BEGIN
          SELECT @Msg = dbo.zf_Translate('Чек с номером ') + CAST(@DocID AS varchar(20)) + dbo.zf_Translate(' не существует.')
          SET @Continue = 0
        END

      IF @Continue = 1 AND (
        SELECT r.CheckRetPayForms
        FROM r_WPRoles r
        JOIN r_WPs w ON r.WPRoleID = w.WPRoleID
        WHERE w.WPID = @WPID
      ) = 1
        BEGIN
          SELECT TOP 1 @PayFormName = f.PayFormName
          FROM t_SalePays d
          JOIN r_PayForms f WITH (NOLOCK)
            ON d.PayFormCode = f.PayFormCode
          JOIN r_DCTypes t WITH (NOLOCK)
            ON f.DCTypeGCode = t.DCTypeGCode
          WHERE f.AutoCalcSum <> 0
            AND f.DCTypeGCode <> 0
            AND d.ChID = @AChID

          IF @PayFormName IS NOT NULL
            BEGIN
              SET @Msg =
                dbo.zf_Translate('Возврат по чеку, содержащему форму оплаты ')
                + @PayFormName
                + dbo.zf_Translate(', при использовании контроля форм оплаты, невозможен.')
              SET @Continue = 0
            END
        END

      IF @Continue = 1
        BEGIN
          SET @CashType = ISNULL(
            (SELECT CashType FROM r_Crs WHERE CRID = @CRID), 0
          )

          SET @SetChangeInetChequeNumForCRRet = ISNULL(
            (
              SELECT r.SetChangeInetChequeNumForCRRet
              FROM r_WPs w WITH (NOLOCK)
              JOIN r_WPRoles r WITH (NOLOCK)
                ON w.WPRoleID = r.WPRoleID
              WHERE w.WPID = @WPID
            ), 0
          )

          IF @CashType = 39 AND @SetChangeInetChequeNumForCRRet = 0
            BEGIN
              SELECT @InetChequeNum = InetChequeNum
              FROM t_CashRegInetCheques WITH (NOLOCK)
              WHERE ChID = @AChID AND DocCode = 11035

              IF @InetChequeNum IS NULL
                BEGIN
                  SET @Msg = dbo.zf_Translate(
                    'Не найден внешний фискальный номер чека продажи. Возврат невозможен.'
                  );
                  SET @Continue = 0
                END
            END
        END
    END

  SELECT @ParamsOut = (
    SELECT
      @SaleDocID AS [SaleDocID],
      @CheckRet AS [CheckRet],
      CONVERT(varchar(19), @DocDate, 126) AS [DocDate],
      @Continue AS [Continue],
      @Msg AS [Msg]
    FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER
  )
END
GO