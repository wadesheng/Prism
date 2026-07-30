# Data Provider Licenses

Prism treats technical API access and legal permission to display market data as separate requirements. A working API key is never evidence that data may be shipped in a commercial product.

## Twelve Data

### Shipping requirement

The Twelve Data adapter is disabled unless all of the following are configured and valid at request time:

- an API key record for provider ID `twelve-data` in the current build's owner-only main SQLite database;
- a business entitlement whose provider ID is exactly `twelve-data`;
- `permitsCommercialDisplay == true`;
- every requested MIC is included in `approvedVenues`;
- the entitlement expiration is absent or strictly in the future.

Failure of any check returns `licenseNotPermitted` before credential lookup or network access. Personal/free credentials cannot be represented as a production entitlement.

### Contract limitations

- Twelve Data describes individual plans as personal and non-commercial. Prism commercial builds require a separately executed business agreement.
- Commercial access to non-US exchanges can require exchange approval, a market-specific data add-on, or a higher business plan. An approved US venue does not imply approval for XSHG, XSHE, or XHKG.
- Displaying data inside Prism and redistributing/exporting raw market data are different rights. Redistribution can require a separate written agreement and must not be inferred from ordinary API access.
- Exchange permissions, delays, plan names, and availability can change. Release review must verify the executed contract and current Twelve Data exchange matrix, not only this document.

Official references:

- [Commercial and personal usage](https://support.twelvedata.com/en/articles/5332349-commercial-and-personal-usage)
- [Twelve Data terms](https://twelvedata.com/terms)
- [Exchange coverage and plan requirements](https://twelvedata.com/exchanges)
- [Batch request and exchange-qualified symbol format](https://support.twelvedata.com/en/articles/5203360-batch-api-requests)

### Technical behavior

Prism requests one daily bar through `/time_series?interval=1day&outputsize=1`. Daily equity timestamps are interpreted in the exchange timezone returned by Twelve Data. These values are labeled delayed/EOD; Prism does not present them as real-time quotes.

For new company-stock positions and official-name refreshes, Prism queries the daily updated `/stocks` reference catalog with the user-entered symbol and `type=Common Stock`, then independently requires an exact normalized symbol match. It accepts only XSHG, XSHE, and BJSE for A shares; XHKG for Hong Kong; and XNAS, XNYS, and XASE for US stocks. Twelve Data Nasdaq segment MICs XNGS, XNMS, and XNCM are unambiguously canonicalized to the supported XNAS venue. Prism excludes ETFs, funds, preferred shares, depositary receipts, OTC instruments, NYSE Arca, delisted results, fuzzy matches, and unauthorized venues. A result on the requested market but outside the configured entitlement fails as `licenseNotPermitted` rather than being presented as “not found.”

The quote and security-directory adapters enforce a 15-second request timeout and a 1 MiB streaming response limit. API keys remain in the current build's owner-only main SQLite database and are redacted from provider and error descriptions. Prism runtime does not read or write Keychain. The request URL must never be logged because it contains the API key query item.

## ECB reference FX

Prism reads the ECB daily XML publication from `eurofxref-daily.xml`. The feed quotes one euro as a number of foreign-currency units. Prism derives a requested `source -> destination` cross as:

`destination units per EUR / source units per EUR`

Every derived rate retains both source observations, the ECB publication date, retrieval time, source URL, and `referenceInformational` usage. A Friday publication may remain the newest available evidence during a weekend or TARGET closing day; it is not relabeled as a weekend market rate.

The ECB states that reference rates are published for information purposes only and strongly discourages their use for transaction purposes. Prism therefore must not describe these values as executable, real-time, bank, card, remittance, or settlement rates.

Official references:

- [ECB euro foreign exchange reference rates](https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/index.en.html)
- [ECB exchange-rate methodology](https://data.ecb.europa.eu/methodology/exchange-rates)
- [ECB reference-rate framework](https://www.ecb.europa.eu/stats/pdf/exchange/Frameworkfortheeuroforeignexchangereferencerates.en.pdf)

## Prohibited fallback

Production builds must not silently fall back to scraped pages, unofficial Yahoo endpoints, personal API plans, or any source without explicit commercial display rights. Unavailable licensed data remains visibly unavailable or stale with provenance.
