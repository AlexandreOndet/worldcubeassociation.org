import React, { useMemo, useState } from 'react';
import { keepPreviousData, useQuery } from '@tanstack/react-query';
import {
  Button, Checkbox, Dropdown, Form, Header, Message, Modal, Table,
} from 'semantic-ui-react';
import WCAQueryClientProvider from '../lib/providers/WCAQueryClientProvider';
import { fetchJsonOrError } from '../lib/requests/fetchWithAuthenticityToken';
import { databaseQueryUrl } from '../lib/requests/routes.js.erb';
import usePagination from '../lib/hooks/usePagination';
import PaginationFooter from '../components/PaginationFooter';

// Placeholders such as :WCA_ID get an input field and are replaced before the query is sent.
// Links shared from the old statistics site rely on this exact syntax.
const PLACEHOLDER = /:[a-zA-Z_]+/g;

const TIME_FORMAT_EXAMPLES = [
  ["wca_statistics_time_format(474, '333', 'single')", '4.74'],
  ["wca_statistics_time_format(-1, '222', 'average')", 'DNF'],
  ["wca_statistics_time_format(2167, '333fm', 'average')", '21.67'],
  ["wca_statistics_time_format(410358601, '333mbf', 'single')", '59/60 (59:46)'],
];

export default function Wrapper({ initialQuery }) {
  return (
    <WCAQueryClientProvider>
      <DatabaseQuery initialQuery={initialQuery} />
    </WCAQueryClientProvider>
  );
}

function DatabaseQuery({ initialQuery }) {
  const [sql, setSql] = useState(initialQuery ?? '');
  const [placeholderValues, setPlaceholderValues] = useState({});
  // `run` is part of the query key, so submitting the same SQL again reruns it
  // instead of showing the cached result.
  const [submission, setSubmission] = useState({ sql: null, run: 0 });
  const [showPositions, setShowPositions] = useState(true);
  const [tieBreakerColumn, setTieBreakerColumn] = useState(null);
  const pagination = usePagination(25);
  const { activePage, entriesPerPage } = pagination;

  const placeholders = useMemo(() => [...new Set(sql.match(PLACEHOLDER))].sort(), [sql]);

  const { data, error, isFetching } = useQuery({
    queryKey: ['database-query', submission, activePage, entriesPerPage],
    queryFn: () => fetchJsonOrError(databaseQueryUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sqlQuery: submission.sql, page: activePage - 1, size: entriesPerPage,
      }),
    }).then((response) => response.data),
    enabled: submission.sql !== null,
    placeholderData: keepPreviousData,
  });

  const submit = () => {
    const url = new URL(window.location.href);
    url.searchParams.set('sqlQuery', sql);
    window.history.replaceState(null, '', url);

    pagination.setActivePage(1);
    setSubmission(({ run }) => ({
      sql: sql.replace(PLACEHOLDER, (placeholder) => placeholderValues[placeholder] ?? placeholder),
      run: run + 1,
    }));
  };

  const submitOnCtrlEnter = (event) => {
    if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) {
      event.target.form.requestSubmit();
    }
  };

  const firstRowNumber = (activePage - 1) * entriesPerPage + 1;
  const isTiedWithPreviousRow = (rows, i) => i > 0
    && tieBreakerColumn !== null
    && rows[i][tieBreakerColumn] === rows[i - 1][tieBreakerColumn];

  return (
    <>
      <Header as="h1">
        Database query
        <Header.Subheader>
          Run read-only SQL on the latest WCA developer export.
          {' '}
          <HelpModal />
        </Header.Subheader>
      </Header>
      <Form onSubmit={submit}>
        <Form.TextArea
          value={sql}
          onChange={(event, { value }) => setSql(value)}
          onKeyDown={submitOnCtrlEnter}
          placeholder="SELECT id, name FROM persons WHERE id = ':WCA_ID'"
          rows={10}
          required
          style={{ fontFamily: 'monospace' }}
        />
        {placeholders.map((placeholder) => (
          <Form.Input
            key={placeholder}
            label={placeholder.substring(1)}
            value={placeholderValues[placeholder] ?? ''}
            onChange={(event, { value }) => setPlaceholderValues(
              (previous) => ({ ...previous, [placeholder]: value }),
            )}
            required
          />
        ))}
        <Button primary type="submit" loading={isFetching} disabled={isFetching}>
          Run (Ctrl+Enter)
        </Button>
      </Form>

      {error && <Message negative content={error.json?.error ?? error.message} />}

      {data && (
        <>
          <p>{`Results posted up to ${data.exportDate}.`}</p>
          <Form>
            <Form.Group inline>
              <Form.Field>
                <Checkbox
                  toggle
                  label="Show positions"
                  checked={showPositions}
                  onChange={(event, { checked }) => setShowPositions(checked)}
                />
              </Form.Field>
              {showPositions && (
                <Form.Field>
                  <Dropdown
                    selection
                    clearable
                    placeholder="Tie breaker column"
                    title="Rows with the same value in this column share a position, shown as -"
                    value={tieBreakerColumn ?? ''}
                    options={data.headers.map((header, i) => ({ key: i, value: i, text: `${i + 1}. ${header}` }))}
                    onChange={(event, { value }) => setTieBreakerColumn(value === '' ? null : value)}
                  />
                </Form.Field>
              )}
            </Form.Group>
          </Form>
          <div style={{ overflowX: 'auto' }}>
            <Table celled compact unstackable>
              <Table.Header>
                <Table.Row>
                  {showPositions && <Table.HeaderCell>#</Table.HeaderCell>}
                  {data.headers.map((header) => (
                    <Table.HeaderCell key={header}>{header}</Table.HeaderCell>
                  ))}
                </Table.Row>
              </Table.Header>
              <Table.Body>
                {data.content.map((row, i) => (
                  // Rows have no identity of their own; the page is replaced as a whole.
                  // eslint-disable-next-line react/no-array-index-key
                  <Table.Row key={i}>
                    {showPositions && (
                      <Table.Cell>{isTiedWithPreviousRow(data.content, i) ? '-' : firstRowNumber + i}</Table.Cell>
                    )}
                    {row.map((value, j) => (
                      <Table.Cell key={data.headers[j]}>{value}</Table.Cell>
                    ))}
                  </Table.Row>
                ))}
              </Table.Body>
            </Table>
          </div>
          <PaginationFooter
            pagination={pagination}
            totalPages={Math.ceil(data.totalElements / entriesPerPage)}
            totalEntries={data.totalElements}
          />
        </>
      )}
    </>
  );
}

function HelpModal() {
  return (
    <Modal trigger={<Button basic compact size="mini" icon="question" type="button" />} closeIcon>
      <Modal.Header>How to query</Modal.Header>
      <Modal.Content>
        <Header as="h4">Placeholders</Header>
        <p>
          Write
          {' '}
          <code>:some_parameter</code>
          {' '}
          in the query and an input appears below it. Its value replaces the placeholder before the
          query runs, as plain text, so add quotes yourself where SQL needs them:
          {' '}
          <code>{'WHERE person_id = \':WCA_ID\''}</code>
          .
        </p>
        <Header as="h4">Time format helper</Header>
        <p>
          <code>wca_statistics_time_format(time_result, event_id, result_type)</code>
          {' '}
          turns a stored result into what the website shows. Examples:
        </p>
        <ul>
          {TIME_FORMAT_EXAMPLES.map(([call, shown]) => (
            <li key={call}>
              <code>{call}</code>
              {`: ${shown}`}
            </li>
          ))}
        </ul>
        <Header as="h4">Limits</Header>
        <p>
          Your query runs inside
          {' '}
          <code>SELECT COUNT(*) FROM (your query) alias</code>
          {' '}
          and a paged
          {' '}
          <code>SELECT * FROM (your query) alias</code>
          , so it must be a single
          {' '}
          <code>SELECT</code>
          {' '}
          with unique column names. An error that mentions
          {' '}
          <code>alias</code>
          {' '}
          usually points to a mistake in your own query. Each of the two statements stops after 30
          seconds, and you can run one query at a time.
        </p>
      </Modal.Content>
    </Modal>
  );
}
