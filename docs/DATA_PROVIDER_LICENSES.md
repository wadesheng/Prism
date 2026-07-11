# Data Provider Licenses

Prism treats technical API access and legal permission to display market data as separate requirements. A working API key is never evidence that data may be shipped in a commercial product.

## Twelve Data

### Shipping requirement

The Twelve Data adapter is disabled unless all of the following are configured and valid at request time:

- a Keychain API key for provider ID `twelve-data`;
- a business entitlement whose provider ID is exactly `twelve-data`;
- `permitsCommercialDisplay == true`;
- every requested MIC is included in `approvedVenues`;
- the entitlement expiration is absent or strictly in the future.

Failure of any check returns `licenseNotPermitted` before Keychain or network access. Personal/free credentials cannot be represented as a production entitlement.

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

Prism currently requests one daily bar through `/time_series?interval=1day&outputsize=1`. Daily equity timestamps are interpreted in the exchange timezone returned by Twelve Data. These values are labeled delayed/EOD; Prism does not present them as real-time quotes.

The adapter enforces a 15-second request timeout and a 1 MiB streaming response limit. API keys remain in Keychain and are redacted from provider and error descriptions. The request URL must never be logged because it contains the API key query item.

## ECB reference FX

The ECB adapter is planned as a separate provider. ECB reference rates will be labeled informational/reference data and must not be described as executable or transaction rates. Its source and usage notes will be added when that adapter is implemented.

## Prohibited fallback

Production builds must not silently fall back to scraped pages, unofficial Yahoo endpoints, personal API plans, or any source without explicit commercial display rights. Unavailable licensed data remains visibly unavailable or stale with provenance.
